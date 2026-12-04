// SPDX-License-Identifier: AGPL-3.0-or-later

import { fromBase64, fromBytea, toBase64, toBytea } from "./bytes";
import { FILES_BUCKET, SUPABASE_ANON_KEY, SUPABASE_URL, type Supabase } from "./supabase";

/**
 * Everything the store asks of the backend (supabase/README.md), as one
 * small interface: the Supabase implementation below, and a fake for unit
 * tests. Bodies are bytes here; how they travel is this file's business.
 */

export type NodeRow = {
  created_at: string;
  deleted: boolean;
  /** When it went into the Trash (set by the server); absent on a row this device has just changed. */
  deleted_at?: string | null;
  id: string;
  kind: "folder" | "canvas";
  name: string;
  /**
   * The tree's owner (spec/collaboration.md §2.3). Sent on insert; a row
   * read from the server always has it. Rows of other owners are shared
   * with this account and never join its own library.
   */
  owner_id?: string;
  parent_id: string | null;
  sort_order: number;
  updated_at: string;
};

export type NodePatch = Partial<Pick<NodeRow, "deleted" | "name" | "parent_id" | "sort_order">>;

export type StickerRow = {
  /** The sticker's content message (spec/board-format.md §8.2). */
  body: Uint8Array;
  created_at: string;
  deleted: boolean;
  file_hashes: string[];
  height: number;
  id: string;
  number: number;
  updated_at: string;
  width: number;
};

/** The account's row of `user_preferences` (spec §9.3): sent whole, the server sets `updated_at`. */
export type PreferencesRow = {
  custom_colours: string[];
  quick_colours: string[];
  updated_at?: string;
};

export type Change = { body: Uint8Array; kind: "snapshot" | "patch"; seq: number };

export type UnusedFile = { ext: string; hash: string; path: string };

/** `get_billing_state()` (docs/billing-contract.md). */
export type BillingState = {
  billing_enabled: boolean;
  entitled: boolean;
  limits: { max_bytes: number | null; max_canvases: number | null };
  period_end: string | null;
  product_id: string | null;
  /**
   * The canvases (also ones in the Trash) that are read-only on the free
   * plan: open, export, move and delete work; content and name do not change.
   */
  read_only_canvases?: string[];
  /** When the read-only set was chosen; null when nothing is read-only. */
  frozen_at?: string | null;
  source: "apple" | "stripe" | "manual" | null;
  status: "active" | "grace" | "billing_retry" | "expired" | "revoked" | null;
  trial_eligible: boolean;
  usage: { bytes: number; canvases: number };
  will_renew: boolean;
};

/** The server refuses with this code when a free-plan limit is reached. */
export const PLAN_LIMIT_CODE = "PT402";
/** The server refuses a change to a read-only canvas with this code (message `board_read_only`). */
export const READ_ONLY_CODE = "PT403";

/**
 * Why a request failed, which decides what the outbox does with it:
 * - `offline`: the server was not reached, or had a passing problem — retry;
 * - `auth`: the session is missing or expired — retry after signing in;
 * - `rejected`: the server refused it for good — set it aside.
 */
export type RemoteFailure = "offline" | "auth" | "rejected";

export class RemoteError extends Error {
  constructor(
    readonly failure: RemoteFailure,
    message: string,
    readonly code?: string
  ) {
    super(message);
    this.name = "RemoteError";
  }
}

export interface Remote {
  appendPatch(boardId: string, patchId: string, body: Uint8Array): Promise<number>;
  /** The account's plan, limits and usage. */
  billingState(): Promise<BillingState>;
  /** The snapshot (when newer than `afterSeq`) and every patch after it. */
  boardChanges(boardId: string, afterSeq: number): Promise<Change[]>;
  compactBoard(boardId: string, snapshot: Uint8Array, seq: number): Promise<boolean>;
  /** Hard delete (purge): cascades to the board, its patches and file rows. */
  deleteNode(id: string): Promise<void>;
  /** The file's bytes, or null when the server does not have it. */
  downloadFile(path: string): Promise<Blob | null>;
  /** The account's preferences row, or null when it has none yet. */
  getPreferences(): Promise<PreferencesRow | null>;
  fileExists(path: string): Promise<boolean>;
  /**
   * Remove the board's `board_files` rows for files it no longer shows:
   * every hash not in `keep`, recorded before `before` (an ISO time).
   */
  forgetBoardFiles(boardId: string, keep: string[], before: string): Promise<void>;
  /**
   * The import of what the device held before accounts is about to be sent:
   * the server lets its canvases past the free plan's limit for a while.
   * Answers when that ends, or null when the account has had its turn.
   */
  legacyImportBegin(): Promise<string | null>;
  /** The import has been sent: the free plan's rules apply again. */
  legacyImportEnd(): Promise<void>;
  /** Create a folder or canvas. A row that already exists is left alone. */
  insertNode(row: NodeRow): Promise<void>;
  /**
   * Send a patch from a page that is going away: no reply is awaited.
   * Returns false when it could not even be handed to the browser.
   */
  keepalivePatch(boardId: string, patchId: string, body: Uint8Array): boolean;
  listNodes(): Promise<NodeRow[]>;
  listStickers(): Promise<StickerRow[]>;
  /** `ownerId`: the board's owner (spec/collaboration.md §2.12); the account's own by default. */
  recordBoardFile(boardId: string, hash: string, ext: string, byteSize: number, ownerId?: string): Promise<void>;
  removeFiles(paths: string[]): Promise<void>;
  unusedBoardFiles(boardId: string, keep: string[]): Promise<UnusedFile[]>;
  updateNode(id: string, patch: NodePatch): Promise<void>;
  /** Add the file. One that is already there (409) is the same file. */
  uploadFile(path: string, bytes: Blob, contentType: string): Promise<void>;
  upsertSticker(row: StickerRow): Promise<void>;
  /** Write the account's preferences row (insert or replace). */
  upsertPreferences(row: PreferencesRow): Promise<void>;
}

/** PostgREST answers at most this many rows per request (`max_rows`). */
export const PAGE = 1000;

export type Failure = { code?: string; details?: string; message: string; status?: number; statusCode?: string | number };

export function classify(error: Failure, status?: number): RemoteError {
  const http = status ?? error.status ?? (error.statusCode !== undefined ? Number(error.statusCode) : undefined);
  const message = error.message || "request failed";
  if (http === 401 || error.code === "PGRST301" || error.code === "PGRST303" || error.code === "28000" || /jwt/i.test(message)) {
    return new RemoteError("auth", message, error.code);
  }
  if (!http || http === 408 || http === 429 || http >= 500 || /failed to fetch|networkerror|load failed|fetch failed/i.test(message)) {
    return new RemoteError("offline", message, error.code);
  }
  return new RemoteError("rejected", message, error.code);
}

export class SupabaseRemote implements Remote {
  /** The access token of the session, kept for `keepalivePatch`. */
  accessToken: string | null = null;

  constructor(private readonly client: Supabase) {}

  private async run<T>(request: PromiseLike<{ data: T; error: Failure | null; status?: number }>): Promise<T> {
    let result: { data: T; error: Failure | null; status?: number };
    try {
      result = await request;
    } catch (error) {
      throw new RemoteError("offline", (error as Error).message);
    }
    if (result.error) throw classify(result.error, result.status);
    return result.data;
  }

  async appendPatch(boardId: string, patchId: string, body: Uint8Array) {
    const seq = await this.run(
      this.client.rpc("append_patch_b64", { p_board_id: boardId, p_body: toBase64(body), p_patch_id: patchId })
    );
    return Number(seq);
  }

  keepalivePatch(boardId: string, patchId: string, body: Uint8Array) {
    if (!this.accessToken) return false;
    const payload = JSON.stringify({ p_board_id: boardId, p_body: toBase64(body), p_patch_id: patchId });
    // Browsers cap keepalive bodies at 64 KiB in total; leave room.
    if (payload.length > 60_000) return false;
    try {
      void fetch(`${SUPABASE_URL}/rest/v1/rpc/append_patch_b64`, {
        body: payload,
        headers: {
          apikey: SUPABASE_ANON_KEY,
          Authorization: `Bearer ${this.accessToken}`,
          "Content-Type": "application/json",
        },
        keepalive: true,
        method: "POST",
      }).catch(() => {});
      return true;
    } catch {
      return false;
    }
  }

  async boardChanges(boardId: string, afterSeq: number) {
    const out: Change[] = [];
    let after = afterSeq;
    for (;;) {
      const rows = await this.run(this.client.rpc("board_changes_b64", { p_after_seq: after, p_board_id: boardId }));
      for (const row of rows ?? []) {
        out.push({ body: fromBase64(row.body), kind: row.kind, seq: Number(row.seq) });
      }
      // Rows come in seq order; a full page means there may be more.
      if (!rows || rows.length < PAGE) return out;
      after = Number(rows[rows.length - 1].seq);
    }
  }

  async compactBoard(boardId: string, snapshot: Uint8Array, seq: number) {
    return Boolean(
      await this.run(
        this.client.rpc("compact_board_b64", { p_board_id: boardId, p_seq: seq, p_snapshot: toBase64(snapshot) })
      )
    );
  }

  async listNodes() {
    const out: NodeRow[] = [];
    for (let from = 0; ; from += PAGE) {
      const rows = await this.run(
        this.client
          .from("library_nodes")
          .select("id,owner_id,parent_id,kind,name,sort_order,deleted,deleted_at,created_at,updated_at")
          .order("id")
          .range(from, from + PAGE - 1)
      );
      out.push(...((rows ?? []) as NodeRow[]));
      if (!rows || rows.length < PAGE) return out;
    }
  }

  async insertNode(row: NodeRow) {
    const { created_at, deleted, id, kind, name, owner_id, parent_id, sort_order } = row;
    await this.run(
      this.client
        .from("library_nodes")
        .upsert(
          { created_at, deleted, id, kind, name, parent_id, sort_order, ...(owner_id ? { owner_id } : {}) },
          { ignoreDuplicates: true, onConflict: "id" }
        )
    );
  }

  async updateNode(id: string, patch: NodePatch) {
    await this.run(this.client.from("library_nodes").update(patch).eq("id", id));
  }

  async deleteNode(id: string) {
    await this.run(this.client.from("library_nodes").delete().eq("id", id));
  }

  async billingState() {
    return (await this.run(this.client.rpc("get_billing_state"))) as BillingState;
  }

  async legacyImportBegin() {
    return ((await this.run(this.client.rpc("legacy_import_begin"))) as string | null) ?? null;
  }

  async legacyImportEnd() {
    await this.run(this.client.rpc("legacy_import_end"));
  }

  async listStickers() {
    const out: StickerRow[] = [];
    for (let from = 0; ; from += PAGE) {
      const rows = await this.run(
        this.client
          .from("stickers")
          .select("id,number,width,height,body,file_hashes,deleted,created_at,updated_at")
          .order("id")
          .range(from, from + PAGE - 1)
      );
      out.push(...((rows ?? []).map((row) => ({ ...row, body: fromBytea(row.body) })) as StickerRow[]));
      if (!rows || rows.length < PAGE) return out;
    }
  }

  async upsertSticker(row: StickerRow) {
    const { body, created_at, deleted, file_hashes, height, id, number, width } = row;
    await this.run(
      this.client
        .from("stickers")
        .upsert({ body: toBytea(body), created_at, deleted, file_hashes, height, id, number, width }, { onConflict: "id" })
    );
  }

  async getPreferences() {
    const rows = await this.run(this.client.from("user_preferences").select("quick_colours,custom_colours,updated_at").limit(1));
    return ((rows ?? [])[0] as PreferencesRow | undefined) ?? null;
  }

  async upsertPreferences(row: PreferencesRow) {
    const { custom_colours, quick_colours } = row;
    await this.run(this.client.from("user_preferences").upsert({ custom_colours, quick_colours }, { onConflict: "user_id" }));
  }

  async fileExists(path: string) {
    const slash = path.lastIndexOf("/");
    const rows = await this.run(
      this.client.storage.from(FILES_BUCKET).list(path.slice(0, slash), { limit: 1, search: path.slice(slash + 1) })
    );
    return (rows ?? []).some((row) => row.name === path.slice(slash + 1));
  }

  async uploadFile(path: string, bytes: Blob, contentType: string) {
    try {
      await this.run(
        this.client.storage.from(FILES_BUCKET).upload(path, bytes, { cacheControl: "31536000", contentType, upsert: false })
      );
    } catch (error) {
      const failure = error as RemoteError & { code?: string };
      // "The resource already exists": the name is the content hash, so it
      // is the same file and there is nothing more to do.
      if (failure.failure === "rejected" && /exists|duplicate/i.test(failure.message)) return;
      throw error;
    }
  }

  async downloadFile(path: string) {
    try {
      return await this.run(this.client.storage.from(FILES_BUCKET).download(path));
    } catch (error) {
      if ((error as RemoteError).failure === "rejected") return null;
      throw error;
    }
  }

  async recordBoardFile(boardId: string, hash: string, ext: string, byteSize: number, ownerId?: string) {
    await this.run(
      this.client
        .from("board_files")
        .upsert(
          { board_id: boardId, byte_size: byteSize, ext: ext as "jpg" | "png", hash, ...(ownerId ? { owner_id: ownerId } : {}) },
          { ignoreDuplicates: true, onConflict: "board_id,hash" }
        )
    );
  }

  async unusedBoardFiles(boardId: string, keep: string[]) {
    return (await this.run(this.client.rpc("unused_board_files", { p_board_id: boardId, p_keep: keep }))) ?? [];
  }

  async removeFiles(paths: string[]) {
    if (paths.length > 0) await this.run(this.client.storage.from(FILES_BUCKET).remove(paths));
  }

  async forgetBoardFiles(boardId: string, keep: string[], before: string) {
    // The rows are listed and deleted by hash in small batches: `keep` can
    // be long (one hash per picture) and would not fit in a URL.
    // Listed in full first (a board can hold more than one page of rows),
    // ordered by hash so the pages do not shift.
    const hashes: string[] = [];
    for (let from = 0; ; from += PAGE) {
      const rows = await this.run(
        this.client
          .from("board_files")
          .select("hash")
          .eq("board_id", boardId)
          .lt("created_at", before)
          .order("hash")
          .range(from, from + PAGE - 1)
      );
      hashes.push(...(rows ?? []).map((row) => row.hash));
      if (!rows || rows.length < PAGE) break;
    }
    const kept = new Set(keep);
    const gone = hashes.filter((hash) => !kept.has(hash));
    for (let at = 0; at < gone.length; at += 50) {
      await this.run(
        this.client.from("board_files").delete().eq("board_id", boardId).lt("created_at", before).in("hash", gone.slice(at, at + 50))
      );
    }
  }
}
