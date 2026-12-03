// SPDX-License-Identifier: AGPL-3.0-or-later

import { emptyBoard, type Board } from "../board/types";
import { packSnapshot, unpackPatch, unpackSnapshot } from "../codec/compress";
import { CodecError } from "../codec/errors";
import { decodeSnapshot, encodePatch, encodeSnapshot } from "../codec/message";
import { isTombstone, mergeAll, recordsOf } from "../codec/records";
import type { LiveRecord, RecordSet, Tombstone } from "../codec/types";
import { createId } from "../createId";
import { fileExt } from "../board/files";
import { BoardReplica, type BoardRecord } from "../sync/board-replica";
import type { AccountFiles } from "./files";
import type { LocalDb, Write } from "./local";
import type { Outbox, OutboxOp } from "./outbox";
import { RemoteError, type Change, type Remote } from "./remote";

/**
 * Boards on Supabase (docs/PLAN.md §5 "How data moves").
 *
 * - **Open:** the device's copy is shown at once; then one `board_changes`
 *   call fetches the snapshot and patches after the last seq this device has
 *   seen, and they are merged per item, last writer wins. A board this
 *   device has never held is fetched first.
 * - **Save:** every history step is folded into the replica; the changed
 *   records go to the device's copy after 0.4 s of quiet and to the outbox as
 *   one patch after 1.5 s — at once when the page is hidden or the board is
 *   left.
 * - **Change checks:** on open, when the tab comes back, and every 30 s
 *   while a board is open and visible (the caller's timer, `check`).
 * - **Compaction:** past 100 patches or 64 KiB of them, the whole board is
 *   read from the server, merged, and written back as the new snapshot.
 *
 * Every read and write of one board goes through a queue, so a merge and a
 * save can never interleave.
 */

export const LOCAL_SAVE_MS = 400;
export const UPLOAD_MS = 1500;
export const COMPACT_PATCHES = 100;
export const COMPACT_BYTES = 64 * 1024;
/** A board in the library is looked at again at most this often. */
export const BACKGROUND_CHECK_MS = 30_000;

/** A board as this device keeps it (`boards` in the local database). */
export type BoardRow = {
  /** The replica's Lamport clock. */
  clock: number;
  /** Ids changed on this device that are not in an outbox patch yet. */
  dirty: string[];
  /** Size of the server's patches after its snapshot, as far as seen. */
  patchBytes: number;
  /** Every server patch up to this seq is merged into `state`. */
  seq: number;
  /** The seq of the server's snapshot, as last seen. */
  snapshotSeq: number;
  /**
   * Everything this device knows of the board — the server's records and
   * its own unsent changes — as a snapshot message in canonical form.
   */
  state: Uint8Array;
};

export type ActiveBoardHandlers = {
  /** Fold won records into the live board (`current`) and each undo step. */
  applyRemote: (apply: (board: Board, current: boolean) => Board) => void;
  getBoard: () => Board;
};

/** The board cannot be opened: why, in words for the page. */
export class BoardUnavailable extends Error {
  constructor(readonly reason: "offline" | "update" | "error", message: string) {
    super(message);
  }
}

type Session = {
  /** Image files to make sure of with the next save: hash → extension. */
  fileChecks: Map<string, string>;
  handlers: ActiveBoardHandlers | null;
  id: string;
  /** Ids of the images on the board, to tell a new one from a moved one. */
  images: Set<string>;
  localTimer: ReturnType<typeof setTimeout> | null;
  /** Changed records not yet in an outbox patch, by id. */
  pending: Map<string, BoardRecord>;
  /** Records won before the page was ready to take them. */
  queued: BoardRecord[];
  replica: BoardReplica | null;
  row: BoardRow | null;
  token: object;
  uploadTimer: ReturnType<typeof setTimeout> | null;
};

const EMPTY_STATE = encodeSnapshot({ records: [], tombstones: [] });

export const emptyBoardRow = (): BoardRow => ({
  clock: 0,
  dirty: [],
  patchBytes: 0,
  seq: 0,
  snapshotSeq: 0,
  state: EMPTY_STATE,
});

const liveImageHashes = (records: Iterable<BoardRecord>) => {
  const hashes = new Set<string>();
  for (const record of records) {
    if (!isTombstone(record) && record.k === "image") hashes.add(record.d.file.hash);
  }
  return hashes;
};

export type BoardStoreDeps = {
  db: LocalDb;
  device: string;
  files: AccountFiles;
  /** Whether the canvas was deleted in the library (nothing is saved then). */
  isDeleted: (id: string) => boolean;
  /** Whether the canvas is read-only on the free plan (the server refuses writes). */
  isReadOnly?: (id: string) => boolean;
  outbox: Outbox;
  remote: Remote;
};

export class BoardStore {
  private active: Session | null = null;
  private readonly queues = new Map<string, Promise<unknown>>();
  private readonly compacting = new Set<string>();
  private readonly checkedAt = new Map<string, number>();
  private readonly listeners = new Set<() => void>();
  /** Bumped whenever a board's stored copy changes (thumbnails re-read). */
  version = 0;

  constructor(private readonly deps: BoardStoreDeps) {}

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  private changed() {
    this.version += 1;
    for (const listener of this.listeners) listener();
  }

  private enqueue<T>(id: string, task: () => Promise<T>): Promise<T> {
    const previous = this.queues.get(id) ?? Promise.resolve();
    const next = previous.then(task, task);
    const settled = next.catch(() => {});
    this.queues.set(id, settled);
    void settled.then(() => {
      if (this.queues.get(id) === settled) this.queues.delete(id);
    });
    return next;
  }

  /** Resolves when nothing is queued for the board any more. */
  idle(id: string): Promise<void> {
    return (this.queues.get(id) ?? Promise.resolve()).then(() => {});
  }

  // ── Local rows ────────────────────────────────────────────────────────

  /** The local write that gives a new canvas its (empty) board. */
  createWrite(id: string): Write {
    return { key: id, store: "boards", value: emptyBoardRow() };
  }

  /** The local write that drops a deleted canvas's board. */
  dropWrite(id: string): Write {
    if (this.active?.id === id) this.cancelTimers(this.active);
    return { key: id, store: "boards", value: undefined };
  }

  /** The board as stored on this device, for a thumbnail; null if absent. */
  async stored(id: string): Promise<Board | null> {
    const row = await this.deps.db.get<BoardRow>("boards", id);
    if (!row) return null;
    return BoardReplica.restore(this.deps.device, decodeSnapshot(row.state)).board();
  }

  /**
   * Run `work` on a board's replica and row — the open board's own, or ones
   * read from the device — and store the result. Inside the board's queue.
   */
  private withBoard<T>(
    id: string,
    work: (replica: BoardReplica, row: BoardRow, session: Session | null) => Promise<T>
  ): Promise<T> {
    return this.enqueue(id, async () => {
      const session = this.active?.id === id && this.active.replica && this.active.row ? this.active : null;
      if (session) {
        const row = session.row!;
        const mark = `${row.seq}/${row.snapshotSeq}/${session.replica!.clock}`;
        const result = await work(session.replica!, row, session);
        const moved = mark !== `${row.seq}/${row.snapshotSeq}/${session.replica!.clock}`;
        if (moved && this.active === session) await this.writeRow(session);
        return result;
      }
      const stored = await this.deps.db.get<BoardRow>("boards", id);
      const row = stored ?? emptyBoardRow();
      const replica = BoardReplica.restore(this.deps.device, decodeSnapshot(row.state), row.clock);
      const mark = `${row.seq}/${row.snapshotSeq}/${replica.clock}`;
      const result = await work(replica, row, null);
      if (!this.deps.isDeleted(id) && mark !== `${row.seq}/${row.snapshotSeq}/${replica.clock}`) {
        row.state = encodeSnapshot(replica.toRecordSet());
        row.clock = replica.clock;
        await this.deps.db.write([{ key: id, store: "boards", value: row }]);
        this.changed();
      }
      return result;
    });
  }

  /** Store the open board's row as it stands (inside the queue). */
  private async writeRow(session: Session, extra: Write[] = []) {
    const { replica, row } = session;
    if (!replica || !row || this.deps.isDeleted(session.id)) return;
    try {
      row.state = encodeSnapshot(replica.toRecordSet());
    } catch (error) {
      console.error("[boards] the board could not be encoded", error);
      return;
    }
    row.clock = replica.clock;
    row.dirty = [...session.pending.keys()];
    await this.deps.db.write([{ key: session.id, store: "boards", value: { ...row } }, ...extra]);
    this.changed();
  }

  // ── Catching up with the server ───────────────────────────────────────

  /**
   * A change's records. A message from a newer format version stops
   * everything (the app must be updated, and nothing may be written over
   * it); a damaged patch is skipped, so one bad save cannot lock the board.
   */
  private async decode(change: Change): Promise<RecordSet> {
    try {
      return change.kind === "snapshot" ? await unpackSnapshot(change.body) : await unpackPatch(change.body);
    } catch (error) {
      if (error instanceof CodecError && error.code === "version") {
        throw new BoardUnavailable("update", "This board was saved by a newer version of Altu Draw. Update to open it.");
      }
      if (change.kind === "patch") {
        console.error("[boards] a saved change could not be read and is skipped", change.seq, error);
        return { records: [], tombstones: [] };
      }
      throw error;
    }
  }

  /** One change check: fetch what is new and merge it. Returns what won. */
  private async catchUp(id: string, replica: BoardReplica, row: BoardRow): Promise<BoardRecord[]> {
    const changes = await this.deps.remote.boardChanges(id, row.seq);
    this.checkedAt.set(id, Date.now());
    const won: BoardRecord[] = [];
    for (const change of changes) {
      const set = await this.decode(change);
      won.push(...replica.merge(recordsOf(set)));
      if (change.kind === "snapshot") {
        row.snapshotSeq = Math.max(row.snapshotSeq, change.seq);
        row.patchBytes = 0;
      } else {
        row.patchBytes += change.body.length;
      }
      row.seq = Math.max(row.seq, change.seq);
    }
    return won;
  }

  private deliver(session: Session | null, won: BoardRecord[]) {
    if (!session || won.length === 0) return;
    for (const record of won) {
      // A change of ours that lost is not worth sending any more.
      session.pending.delete(record.id);
      if (isTombstone(record)) session.images.delete(record.id);
      else if (record.k === "image") session.images.add(record.id);
    }
    const replica = session.replica!;
    if (session.handlers) session.handlers.applyRemote((board, current) => replica.applyTo(board, won, current));
    else session.queued.push(...won);
  }

  /**
   * Ask the server for changes to a board (the open one, or one in the
   * library) and merge them. Then compact if the board has grown past the
   * limits. Network problems are the caller's to ignore.
   */
  check(id: string): Promise<void> {
    return this.withBoard(id, async (replica, row, session) => {
      this.deliver(session, await this.catchUp(id, replica, row));
    }).then(() => this.maybeCompact(id));
  }

  /** Background catch-up for boards shown in the library, one at a time. */
  async refresh(ids: string[]) {
    for (const id of ids) {
      if (this.active?.id === id || this.deps.isDeleted(id)) continue;
      if (Date.now() - (this.checkedAt.get(id) ?? 0) < BACKGROUND_CHECK_MS) continue;
      try {
        await this.check(id);
      } catch (error) {
        if (error instanceof RemoteError && error.failure !== "rejected") return;
      }
    }
  }

  /** The outbox sent one of this device's patches; the server numbered it. */
  patchSent(id: string, seq: number, size: number): Promise<void> {
    return this.withBoard(id, async (replica, row, session) => {
      if (seq === row.seq + 1) {
        row.seq = seq;
        row.patchBytes += size;
      } else if (seq > row.seq) {
        // Another device saved in between: fetch what this one has missed.
        this.deliver(session, await this.catchUp(id, replica, row));
      }
    })
      .then(() => this.maybeCompact(id))
      .catch(() => {});
  }

  // ── Compaction ────────────────────────────────────────────────────────

  private async maybeCompact(id: string) {
    const row = this.active?.id === id ? this.active.row : await this.deps.db.get<BoardRow>("boards", id);
    if (!row || this.compacting.has(id) || this.deps.isReadOnly?.(id)) return;
    if (row.seq - row.snapshotSeq < COMPACT_PATCHES && row.patchBytes < COMPACT_BYTES) return;
    this.compacting.add(id);
    try {
      await this.compact(id);
    } catch (error) {
      if (!(error instanceof RemoteError)) console.error("[boards] compaction failed", error);
    } finally {
      this.compacting.delete(id);
    }
  }

  /**
   * Write a new snapshot: the server's whole board — its snapshot and every
   * patch — merged. Read fresh from the server rather than taken from this
   * device's copy, so the snapshot holds exactly the patches up to its seq
   * and nothing that is still waiting in this device's outbox.
   *
   * `compact_board` answers false when another device got there first;
   * either way the board on the server is at least at that seq.
   */
  async compact(id: string): Promise<boolean> {
    const changes = await this.deps.remote.boardChanges(id, 0);
    if (changes.length === 0) return false;
    let snapshot: RecordSet | null = null;
    const patches: RecordSet[] = [];
    let seq = 0;
    for (const change of changes) {
      const set = await this.decode(change);
      if (change.kind === "snapshot") snapshot = set;
      else patches.push(set);
      seq = Math.max(seq, change.seq);
    }
    const merged = mergeAll(snapshot, patches);
    // No patches: another device has just compacted; only take note of it.
    const written =
      patches.length > 0 && (await this.deps.remote.compactBoard(id, await packSnapshot(merged), seq));

    let keep = liveImageHashes(merged.records);
    await this.withBoard(id, async (replica, row, session) => {
      // The whole board was just read: this device has caught up to `seq`.
      this.deliver(session, replica.merge(recordsOf(merged)));
      row.seq = Math.max(row.seq, seq);
      row.snapshotSeq = Math.max(row.snapshotSeq, seq);
      row.patchBytes = 0;
      keep = new Set([...keep, ...liveImageHashes(replica.records.values())]);
    });
    if (written) await this.deps.files.cleanupBoard(id, [...keep]).catch(() => {});
    return written;
  }

  /**
   * Take in a whole board from before accounts (store/legacy.ts): merged
   * into the device's copy and queued as one patch, with its image files.
   */
  async importBoard(id: string, set: RecordSet, patchId: string) {
    if (!(await this.deps.db.get<BoardRow>("boards", id))) await this.deps.db.write([this.createWrite(id)]);
    await this.withBoard(id, async (replica) => {
      replica.merge(recordsOf(set));
    });
    if (set.records.length + set.tombstones.length === 0) return;
    const ops: OutboxOp[] = [];
    for (const record of set.records) {
      if (record.k === "image") ops.push({ boardId: id, ext: fileExt(record.d.file.format), hash: record.d.file.hash, t: "file" });
    }
    ops.push({ boardId: id, body: encodePatch(set), patchId, t: "patch" });
    await this.deps.db.write(this.deps.outbox.queue(ops));
  }

  /**
   * The whole board for the account export: caught up with the server when
   * it can be reached, as a snapshot message in canonical form (what
   * spec/board-format.md calls a board file) and as the board itself. Works
   * for a canvas in the Trash too. Throws only when this device has no copy
   * and the server cannot be reached.
   */
  exportState(id: string): Promise<{ board: Board; bytes: Uint8Array }> {
    return this.withBoard(id, async (replica, row, session) => {
      const known = session !== null || (await this.deps.db.get<BoardRow>("boards", id)) !== undefined;
      try {
        this.deliver(session, await this.catchUp(id, replica, row));
      } catch (error) {
        if (!known || !(error instanceof RemoteError) || error.failure === "rejected") throw error;
      }
      return { board: replica.board(), bytes: encodeSnapshot(replica.toRecordSet()) };
    });
  }

  // ── The open board ────────────────────────────────────────────────────

  /**
   * Open a canvas for editing. Resolves with the board to show: the
   * device's copy, or — for a board this device has never held — what the
   * server has.
   */
  open(id: string): { board: Promise<Board>; release: () => void } {
    if (this.active) this.release(this.active.token);
    const token = {};
    const session: Session = {
      fileChecks: new Map(),
      handlers: null,
      id,
      images: new Set(),
      localTimer: null,
      pending: new Map(),
      queued: [],
      replica: null,
      row: null,
      token,
      uploadTimer: null,
    };
    this.active = session;
    const board = this.enqueue(id, async () => {
      const stored = await this.deps.db.get<BoardRow>("boards", id);
      const row = stored ?? emptyBoardRow();
      const replica = BoardReplica.restore(this.deps.device, decodeSnapshot(row.state), row.clock);
      if (!stored) {
        try {
          await this.catchUp(id, replica, row);
        } catch (error) {
          if (error instanceof BoardUnavailable) throw error;
          const offline = error instanceof RemoteError && error.failure !== "rejected";
          throw new BoardUnavailable(
            offline ? "offline" : "error",
            offline
              ? "This board has not been opened on this device yet. Connect to the internet to open it."
              : "This board could not be opened."
          );
        }
      }
      session.replica = replica;
      session.row = row;
      for (const dirty of row.dirty) {
        const record = replica.records.get(dirty);
        if (record) session.pending.set(dirty, record);
      }
      for (const record of replica.records.values()) {
        if (!isTombstone(record) && record.k === "image") session.images.add(record.id);
      }
      if (!stored && this.active === session) await this.writeRow(session);
      return replica.board();
    });
    // The device's copy is on screen; now see what the server has.
    void board.then(
      () => {
        if (this.active === session) void this.checkActive();
      },
      () => {}
    );
    return { board, release: () => this.release(token) };
  }

  private release(token: object) {
    const session = this.active;
    if (!session || session.token !== token) return;
    this.save(session, false);
    this.active = null;
  }

  /** The page has the board on screen: start feeding it. */
  attach(id: string, handlers: ActiveBoardHandlers): () => void {
    const session = this.active;
    if (!session || session.id !== id) return () => {};
    session.handlers = handlers;
    if (session.queued.length > 0 && session.replica) {
      const replica = session.replica;
      const won = session.queued;
      session.queued = [];
      handlers.applyRemote((board, current) => replica.applyTo(board, won, current));
    }
    return () => {
      if (this.active === session) {
        this.save(session, false);
        session.handlers = null;
      }
    };
  }

  /** Fold a local change on the open board in; it is saved soon. */
  commitLocal(id: string, board: Board) {
    const session = this.active;
    if (!session || session.id !== id || !session.replica) return;
    for (const record of session.replica.commit(board)) {
      session.pending.set(record.id, record);
      if (isTombstone(record)) {
        session.images.delete(record.id);
      } else if (record.k === "image" && !session.images.has(record.id)) {
        // A picture new to the board — imported, pasted, or brought back by
        // undo: make sure its file is (still) on the server.
        session.images.add(record.id);
        session.fileChecks.set(record.d.file.hash, fileExt(record.d.file.format));
      }
    }
    this.saveSoon();
  }

  /** Save the open board soon: the device's copy first, then the server. */
  saveSoon() {
    const session = this.active;
    if (!session) return;
    if (session.localTimer) clearTimeout(session.localTimer);
    session.localTimer = setTimeout(() => {
      session.localTimer = null;
      if (this.active === session) void this.enqueue(session.id, () => this.writeRow(session)).catch(() => {});
    }, LOCAL_SAVE_MS);
    if (session.uploadTimer) clearTimeout(session.uploadTimer);
    session.uploadTimer = setTimeout(() => {
      session.uploadTimer = null;
      if (this.active === session) this.save(session, false);
    }, UPLOAD_MS);
  }

  private cancelTimers(session: Session) {
    if (session.localTimer) clearTimeout(session.localTimer);
    if (session.uploadTimer) clearTimeout(session.uploadTimer);
    session.localTimer = null;
    session.uploadTimer = null;
  }

  /**
   * Save now: one patch with every record changed since the last save goes
   * into the outbox, in the same local transaction as the board's copy.
   * With `leaving` (the page is being hidden or closed) the patch is also
   * handed to the browser as a keep-alive request, which is sent even if
   * the page is gone before the local write finishes; the outbox sends it
   * again later and the server stores it once (`patch_id`).
   */
  private save(session: Session, leaving: boolean) {
    this.cancelTimers(session);
    const { replica, row } = session;
    if (!replica || !row || this.deps.isDeleted(session.id)) return;
    const ops: OutboxOp[] = [];
    let handedOver = false;
    if (session.pending.size > 0) {
      const records: LiveRecord[] = [];
      const tombstones: Tombstone[] = [];
      for (const record of session.pending.values()) {
        if (isTombstone(record)) tombstones.push(record);
        else records.push(record);
      }
      let body: Uint8Array;
      try {
        body = encodePatch({ records, tombstones });
      } catch (error) {
        console.error("[boards] the change could not be encoded", error);
        return;
      }
      session.pending.clear();
      for (const [hash, ext] of session.fileChecks) ops.push({ boardId: session.id, ext, hash, t: "file" });
      session.fileChecks.clear();
      const patchId = createId();
      ops.push({ boardId: session.id, body, patchId, t: "patch" });
      handedOver = leaving && this.deps.remote.keepalivePatch(session.id, patchId, body);
    }
    // Queued here, not inside the task: the order of saves is the order of calls.
    const queued = ops.length > 0 ? this.deps.outbox.queue(ops) : [];
    void this.enqueue(session.id, () => this.writeRow(session, queued))
      // A patch the browser already has is left for the next flush, which
      // the server answers with the seq it gave the first copy.
      .then(() => (ops.length > 0 && !handedOver ? this.deps.outbox.flush() : undefined))
      .catch((error) => console.error("[boards] save failed", error));
  }

  /** Save the open board at once (the tab is hidden or closing). */
  saveNow(leaving = true) {
    if (this.active) this.save(this.active, leaving);
  }

  /** A change check for the open board; problems reaching the server pass. */
  async checkActive(): Promise<void> {
    const session = this.active;
    if (!session) return;
    try {
      await this.check(session.id);
    } catch (error) {
      // A board saved by a newer version keeps working from this device's
      // copy; opening it elsewhere is where the person is told to update.
      if (!(error instanceof RemoteError) && !(error instanceof BoardUnavailable)) {
        console.error("[boards] change check failed", error);
      }
    }
  }

  /** Whether the open board has changes that are not in the outbox yet. */
  get unsaved(): boolean {
    const session = this.active;
    return session !== null && (session.pending.size > 0 || session.uploadTimer !== null);
  }

  get activeId(): string | null {
    return this.active?.id ?? null;
  }

  /** The open board as the engine has it (tests and diagnostics). */
  liveBoard(): Board {
    return this.active?.handlers?.getBoard() ?? emptyBoard();
  }
}
