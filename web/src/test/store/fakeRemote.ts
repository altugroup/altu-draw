// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  RemoteError,
  PLAN_LIMIT_CODE,
  READ_ONLY_CODE,
  type BillingState,
  type Change,
  type NodePatch,
  type NodeRow,
  type PreferencesRow,
  type Remote,
  type StickerRow,
  type UnusedFile,
} from "../../app/_lib/store/remote";

/**
 * The backend in memory, for unit tests: one `FakeServer` is the account's
 * data, and each device talks to it through its own `FakeRemote` (which can
 * be taken offline). It follows the SQL in supabase/migrations: sequence
 * numbers, idempotent `patch_id`, compaction, and the file-cleanup rules.
 */

type ServerBoard = {
  head: number;
  patches: { body: Uint8Array; patchId: string; seq: number }[];
  snapshot: Uint8Array | null;
  snapshotSeq: number;
};

type BoardFile = { at: number; ext: string; hash: string };

const HOUR = 60 * 60 * 1000;

export class FakeServer {
  /** The server's clock (ms); tests move it. Starts at the real time: the store compares it with the device's clock (the files' grace hour). */
  now = Date.now();
  readonly nodes = new Map<string, NodeRow>();
  readonly boards = new Map<string, ServerBoard>();
  readonly boardFiles = new Map<string, BoardFile[]>();
  /** Storage: path → bytes. */
  readonly files = new Map<string, Uint8Array>();
  readonly stickers = new Map<string, StickerRow>();
  /** The account's `user_preferences` row; null until one is written. */
  preferences: PreferencesRow | null = null;
  /** The account's plan as `get_billing_state` answers it; null = billing off. */
  plan: { entitled: boolean; maxCanvases: number | null } | null = null;
  /** Canvases that are read-only on the free plan (the server's frozen set). */
  readonly readOnly = new Set<string>();
  /** Whether the legacy import window is open (canvases pass the limit). */
  importing = false;
  /** The account has had its one import window (legacy_import_begin answers null and opens nothing). */
  importUsed = false;
  /** Every upload that stored a new file, by path. */
  readonly uploads: string[] = [];

  iso() {
    return new Date(this.now).toISOString();
  }
}

export class FakeRemote implements Remote {
  offline = false;
  /** The next call fails as "offline" *after* the server has done the work. */
  loseNextReply = false;
  /** Called at the start of every request; tests use it to interleave devices. */
  before: (call: string) => void | Promise<void> = () => {};
  readonly calls: string[] = [];
  readonly keepalives: { boardId: string; body: Uint8Array; patchId: string }[] = [];
  /** Whether keepalive requests reach the server (false: the page died first). */
  deliverKeepalive = true;

  constructor(
    readonly server: FakeServer,
    readonly userId = "user-1"
  ) {}

  private async enter(call: string) {
    this.calls.push(call);
    await this.before(call);
    if (this.offline) throw new RemoteError("offline", "Failed to fetch");
  }

  private leave() {
    if (this.loseNextReply) {
      this.loseNextReply = false;
      throw new RemoteError("offline", "the reply was lost");
    }
  }

  private board(id: string): ServerBoard {
    const board = this.server.boards.get(id);
    if (!board) throw new RemoteError("rejected", "board not found", "P0002");
    return board;
  }

  private append(boardId: string, patchId: string, body: Uint8Array): number {
    const board = this.board(boardId);
    const known = board.patches.find((patch) => patch.patchId === patchId);
    if (known) return known.seq;
    if (this.locked(boardId)) throw new RemoteError("rejected", "board_read_only", READ_ONLY_CODE);
    board.head += 1;
    board.patches.push({ body: body.slice(), patchId, seq: board.head });
    return board.head;
  }

  async appendPatch(boardId: string, patchId: string, body: Uint8Array) {
    await this.enter("appendPatch");
    const seq = this.append(boardId, patchId, body);
    this.leave();
    return seq;
  }

  keepalivePatch(boardId: string, patchId: string, body: Uint8Array) {
    this.calls.push("keepalivePatch");
    this.keepalives.push({ boardId, body, patchId });
    if (this.offline || !this.deliverKeepalive) return true;
    // The page compresses nothing here: the keep-alive body is the canonical
    // patch, which the server stores as it is (DEFLATE is optional, §2).
    try {
      this.append(boardId, patchId, body);
    } catch {
      // No reply is read.
    }
    return true;
  }

  async boardChanges(boardId: string, afterSeq: number) {
    await this.enter("boardChanges");
    const board = this.server.boards.get(boardId);
    const out: Change[] = [];
    if (!board) return out;
    if (board.snapshot && board.snapshotSeq > afterSeq) {
      out.push({ body: board.snapshot.slice(), kind: "snapshot", seq: board.snapshotSeq });
    }
    for (const patch of board.patches) {
      if (patch.seq > afterSeq) out.push({ body: patch.body.slice(), kind: "patch", seq: patch.seq });
    }
    return out;
  }

  async compactBoard(boardId: string, snapshot: Uint8Array, seq: number) {
    await this.enter("compactBoard");
    const board = this.board(boardId);
    if (this.locked(boardId)) throw new RemoteError("rejected", "board_read_only", READ_ONLY_CODE);
    if (seq > board.head) throw new RemoteError("rejected", "seq is beyond the newest patch", "22023");
    if (seq <= board.snapshotSeq) return false;
    board.snapshot = snapshot.slice();
    board.snapshotSeq = seq;
    board.patches = board.patches.filter((patch) => patch.seq > seq);
    return true;
  }

  private liveCanvases() {
    return [...this.server.nodes.values()].filter((row) => row.kind === "canvas" && !row.deleted).length;
  }

  private locked(id: string) {
    const plan = this.server.plan;
    return plan !== null && !plan.entitled && this.server.readOnly.has(id);
  }

  async legacyImportBegin() {
    await this.enter("legacyImportBegin");
    if (this.server.importUsed) return null;
    this.server.importUsed = true;
    this.server.importing = true;
    return this.server.iso();
  }

  async legacyImportEnd() {
    await this.enter("legacyImportEnd");
    this.server.importing = false;
  }

  private overLimit() {
    const plan = this.server.plan;
    if (this.server.importing) return false;
    return plan !== null && !plan.entitled && plan.maxCanvases !== null && this.liveCanvases() >= plan.maxCanvases;
  }

  async billingState(): Promise<BillingState> {
    await this.enter("billingState");
    const plan = this.server.plan;
    return {
      billing_enabled: plan !== null,
      entitled: plan === null || plan.entitled,
      limits: { max_bytes: null, max_canvases: plan?.maxCanvases ?? 3 },
      period_end: null,
      product_id: null,
      read_only_canvases: plan !== null && !plan.entitled ? [...this.server.readOnly] : [],
      source: null,
      status: null,
      trial_eligible: true,
      usage: { bytes: 0, canvases: this.liveCanvases() },
      will_renew: false,
    };
  }

  async listNodes() {
    await this.enter("listNodes");
    return [...this.server.nodes.values()].map((row) => ({ ...row }));
  }

  async insertNode(row: NodeRow) {
    await this.enter("insertNode");
    if (!this.server.nodes.has(row.id)) {
      if (row.kind === "canvas" && !row.deleted && this.overLimit()) {
        throw new RemoteError("rejected", "plan_limit_canvases", PLAN_LIMIT_CODE);
      }
      this.server.nodes.set(row.id, { ...row, deleted_at: row.deleted ? this.server.iso() : null, updated_at: this.server.iso() });
      if (row.kind === "canvas") this.server.boards.set(row.id, { head: 0, patches: [], snapshot: null, snapshotSeq: 0 });
    }
    this.leave();
  }

  async updateNode(id: string, patch: NodePatch) {
    await this.enter("updateNode");
    const row = this.server.nodes.get(id);
    if (!row) return;
    if (patch.name !== undefined && patch.name !== row.name && this.locked(id)) {
      throw new RemoteError("rejected", "board_read_only", READ_ONLY_CODE);
    }
    const restoring = row.deleted && patch.deleted === false;
    if (restoring && row.kind === "canvas" && this.overLimit()) {
      throw new RemoteError("rejected", "plan_limit_canvases", PLAN_LIMIT_CODE);
    }
    const deleted_at = patch.deleted === undefined ? row.deleted_at : patch.deleted ? (row.deleted ? row.deleted_at : this.server.iso()) : null;
    this.server.nodes.set(id, { ...row, ...patch, deleted_at, updated_at: this.server.iso() });
  }

  async deleteNode(id: string) {
    await this.enter("deleteNode");
    // Cascades, as the foreign keys do.
    const doomed = [id];
    for (let at = 0; at < doomed.length; at += 1) {
      for (const row of this.server.nodes.values()) if (row.parent_id === doomed[at]) doomed.push(row.id);
    }
    for (const gone of doomed) {
      this.server.nodes.delete(gone);
      this.server.boards.delete(gone);
      this.server.boardFiles.delete(gone);
    }
  }

  async listStickers() {
    await this.enter("listStickers");
    return [...this.server.stickers.values()].map((row) => ({ ...row, body: row.body.slice() }));
  }

  async upsertSticker(row: StickerRow) {
    await this.enter("upsertSticker");
    this.server.stickers.set(row.id, { ...row, body: row.body.slice(), updated_at: this.server.iso() });
  }

  async getPreferences() {
    await this.enter("getPreferences");
    const row = this.server.preferences;
    return row ? { ...row, custom_colours: [...row.custom_colours], quick_colours: [...row.quick_colours] } : null;
  }

  async upsertPreferences(row: PreferencesRow) {
    await this.enter("upsertPreferences");
    // The table's checks (migration user_preferences).
    if (row.quick_colours.length < 1 || row.quick_colours.length > 8 || row.custom_colours.length > 16) {
      throw new RemoteError("rejected", "user_preferences check", "23514");
    }
    this.server.preferences = { custom_colours: [...row.custom_colours], quick_colours: [...row.quick_colours], updated_at: this.server.iso() };
  }

  async fileExists(path: string) {
    await this.enter("fileExists");
    return this.server.files.has(path);
  }

  async uploadFile(path: string, bytes: Blob) {
    await this.enter("uploadFile");
    if (this.server.files.has(path)) return; // 409: the same file
    this.server.files.set(path, new Uint8Array(await bytes.arrayBuffer()));
    this.server.uploads.push(path);
  }

  async downloadFile(path: string) {
    await this.enter("downloadFile");
    const bytes = this.server.files.get(path);
    return bytes ? new Blob([bytes.slice().buffer]) : null;
  }

  async recordBoardFile(boardId: string, hash: string, ext: string) {
    await this.enter("recordBoardFile");
    this.board(boardId);
    const rows = this.server.boardFiles.get(boardId) ?? [];
    if (!rows.some((row) => row.hash === hash)) rows.push({ at: this.server.now, ext, hash });
    this.server.boardFiles.set(boardId, rows);
  }

  async unusedBoardFiles(boardId: string, keep: string[]) {
    await this.enter("unusedBoardFiles");
    const out: UnusedFile[] = [];
    for (const file of this.server.boardFiles.get(boardId) ?? []) {
      if (keep.includes(file.hash) || file.at >= this.server.now - HOUR) continue;
      const elsewhere = [...this.server.boardFiles].some(
        ([other, rows]) => other !== boardId && rows.some((row) => row.hash === file.hash)
      );
      const inSticker = [...this.server.stickers.values()].some((sticker) => !sticker.deleted && sticker.file_hashes.includes(file.hash));
      if (!elsewhere && !inSticker) out.push({ ext: file.ext, hash: file.hash, path: `${this.userId}/${file.hash}.${file.ext}` });
    }
    return out;
  }

  async removeFiles(paths: string[]) {
    await this.enter("removeFiles");
    for (const path of paths) this.server.files.delete(path);
  }

  async forgetBoardFiles(boardId: string, keep: string[], before: string) {
    await this.enter("forgetBoardFiles");
    const rows = this.server.boardFiles.get(boardId) ?? [];
    this.server.boardFiles.set(
      boardId,
      rows.filter((row) => keep.includes(row.hash) || row.at >= Date.parse(before))
    );
  }
}
