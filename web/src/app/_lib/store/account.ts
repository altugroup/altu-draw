// SPDX-License-Identifier: AGPL-3.0-or-later

import { setFileStore } from "../board/files";
import { importImage } from "../board/imports/images";
import { deflateMessage } from "../codec/compress";
import { decodeSnapshot, encodePatch, encodeSnapshot } from "../codec/message";
import { boardOfRecords } from "../codec/records";
import { clearBoardClipboard, lowestFreeNumber, setStickerBackend } from "../stickers";
import { openPaywall } from "../ui/dialogs";
import { Auth, type SessionUser } from "./auth";
import { BillingStore } from "./billing";
import { BoardStore } from "./boards";
import { sha256Hex, uuidFromName } from "./bytes";
import { acquireDeviceId, forgetOldDeviceIds } from "./device";
import { AccountFiles } from "./files";
import { LEGACY_DB, legacyBoardRecords, legacyNodes, legacySticker, readLegacyDb, type ImageConverter, type LegacyData } from "./legacy";
import { LibraryStore } from "./library";
import { DB_PREFIX, openLocalDb, type LocalDb } from "./local";
import { Outbox, type OutboxOp } from "./outbox";
import { PLAN_LIMIT_CODE, READ_ONLY_CODE, RemoteError, SupabaseRemote, type BillingState, type Remote } from "./remote";
import { StickerStore, rowOfSticker } from "./stickers";
import { AUTH_STORAGE_KEY, supabase } from "./supabase";

/**
 * One signed-in account on this device: its local database, the outbox and
 * the library, board, sticker and file stores built on them.
 */

/** How often a visible page looks for other devices' changes. */
export const CHECK_MS = 30_000;

export const LEGACY_FLAG = "altu-draw.legacy-imported";
/**
 * Set while old boards wait on this device because the free plan's limit
 * refused them. They wait in the account's outbox, which sign-out removes:
 * with this set, sign-out also forgets that the import happened and keeps
 * the old database, so the next sign-in imports again (ids are derived, so
 * nothing doubles) and an account with Plus gets the rest.
 */
export const LEGACY_PENDING = "altu-draw.legacy-pending";

/**
 * What sign-out leaves in localStorage: settings of the browser, nothing of
 * the account and nothing that identifies the device. Everything else there
 * is removed (web/README.md "What is kept on the device").
 */
export const KEPT_LOCAL_KEYS = ["canvas.pencilOnly", LEGACY_FLAG, "altu-draw.lang"];

export class Account {
  readonly outbox: Outbox;
  readonly files: AccountFiles;
  readonly boards: BoardStore;
  readonly library: LibraryStore;
  readonly stickers: StickerStore;
  readonly billing: BillingStore;
  /** Pages showing the library: it is reloaded on the 30 s timer for them. */
  libraryWatchers = 0;
  private disposed = false;

  constructor(
    readonly user: SessionUser,
    readonly db: LocalDb,
    readonly remote: Remote,
    readonly device: string,
    private readonly onChange: () => void
  ) {
    this.outbox = new Outbox(db, (op) => this.send(op), onChange, (op, code) => this.refused(op, code));
    this.billing = new BillingStore(db, remote, (previous, next) => {
      // Subscribed (or billing was switched off): what a plan limit held
      // back is sent now, and what was refused behind it.
      const freed = !next.billing_enabled || next.entitled;
      if (freed && this.outbox.state.failed > 0) {
        void this.outbox.retryFailed(
          (entry) => entry.code === PLAN_LIMIT_CODE || entry.code === READ_ONLY_CODE || entry.code === "P0002"
        );
      } else if (this.outbox.state.failed > 0) {
        // Still on the free plan, but a canvas stopped being read-only (the
        // account is down to the limit): what was refused for it is sent.
        const was = new Set(previous?.read_only_canvases ?? []);
        const is = new Set(next.read_only_canvases ?? []);
        const opened = [...was].filter((id) => !is.has(id));
        if (opened.length > 0) {
          void this.outbox.retryFailed(
            (entry) => entry.code === READ_ONLY_CODE && entry.op.t === "patch" && opened.includes(entry.op.boardId)
          );
        }
      }
      if (previous === null || JSON.stringify(previous) !== JSON.stringify(next)) onChange();
    });
    this.files = new AccountFiles(user.id, db, remote);
    this.boards = new BoardStore({
      db,
      device,
      files: this.files,
      isDeleted: (id) => this.library.isDeleted(id),
      isReadOnly: (id) => this.billing.isReadOnly(id),
      outbox: this.outbox,
      remote,
    });
    this.library = new LibraryStore({
      boards: this.boards,
      db,
      files: this.files,
      isReadOnly: (id) => this.billing.isReadOnly(id),
      onChange,
      outbox: this.outbox,
      remote,
    });
    this.stickers = new StickerStore(db, remote, this.outbox);
  }

  async load() {
    await this.outbox.load();
    await Promise.all([this.library.load(), this.stickers.load(), this.billing.load()]);
  }

  /**
   * The server refused a change for good. A plan limit shows the paywall:
   * a new canvas stays on this device, held until there is room for it; a
   * restore from the Trash is undone.
   */
  private refused(op: OutboxOp, code: string | undefined) {
    if (code === READ_ONLY_CODE) {
      // The canvas is read-only on the free plan and this device did not
      // know (the change was made offline, or just before the plan ended).
      // A save stays on this device: the board's copy here keeps it, the
      // entry is set aside, and both are sent if the account subscribes
      // (or gets down to the limit). A rename is taken back.
      if (op.t === "node-update") {
        void this.outbox.discard((entry) => entry.op === op).then(() => this.library.refresh().catch(() => {}));
      }
      void this.billing.refresh().catch(() => {});
      return;
    }
    if (code !== PLAN_LIMIT_CODE) return;
    if (op.t === "node-insert" && op.legacy) {
      // An old board from before accounts, beyond the free plan's limit: it
      // waits here (the library says how many) and is sent after subscribing.
      setFlag(LEGACY_PENDING, "1");
      void this.billing.refresh().catch(() => {});
      this.onChange();
      return;
    }
    if (op.t === "node-update" && op.patch.deleted === false) {
      this.library.undoRestore(op.id);
      void this.outbox.discard((entry) => entry.op === op);
    }
    void this.billing.refresh().catch(() => {});
    openPaywall(op.t === "file" ? "bytes" : "canvases");
  }

  /**
   * Whether the canvas has saves the server refused because it is
   * read-only: they exist on this device only.
   */
  unsyncedReadOnly(id: string): boolean {
    return this.outbox
      .failedEntries()
      .some((entry) => entry.code === READ_ONLY_CODE && entry.op.t === "patch" && entry.op.boardId === id);
  }

  /** How many old boards (from before accounts) the free plan's limit refused; they wait on this device. */
  legacyRefused(): number {
    return this.outbox
      .failedEntries()
      .filter(
        ({ code, op }) =>
          code === PLAN_LIMIT_CODE && op.t === "node-insert" && op.legacy === true && op.row.kind === "canvas" && !this.library.isDeleted(op.row.id)
      ).length;
  }

  /** Carry out one outbox entry. */
  private async send(op: OutboxOp): Promise<void> {
    switch (op.t) {
      case "legacy":
        try {
          if (op.end) {
            await this.remote.legacyImportEnd();
            void this.billing.refresh().catch(() => {});
          } else {
            await this.remote.legacyImportBegin();
          }
        } catch (error) {
          // A server without this (an older self-hosted database): carry on.
          if (!(error instanceof RemoteError) || error.failure !== "rejected") throw error;
        }
        return;
      case "node-insert":
        return this.remote.insertNode(op.row);
      case "node-update":
        return this.remote.updateNode(op.id, op.patch);
      case "node-purge": {
        if (op.kind === "canvas") {
          const unused = await this.remote.unusedBoardFiles(op.id, []);
          await this.remote.removeFiles(unused.map((file) => file.path));
        }
        return this.remote.deleteNode(op.id);
      }
      case "file":
        return this.files.ensureRemote(op.boardId, op.hash, op.ext);
      case "sticker":
        return this.remote.upsertSticker(op.row);
      case "patch": {
        const packed = await deflateMessage(op.body);
        const seq = await this.remote.appendPatch(op.boardId, op.patchId, packed);
        void this.boards.patchSent(op.boardId, seq, packed.length);
        return;
      }
    }
  }

  /**
   * Catch up with the server: send what is queued, look for changes to the
   * open board, and reload the library and stickers. Called when the page
   * loads, comes back to the front or goes online, and every 30 s while it
   * is visible (then the library is only reloaded if it is on screen).
   */
  async sync(reason: "start" | "front" | "timer") {
    if (this.disposed) return;
    const ignore = (error: unknown) => {
      if (!(error instanceof RemoteError)) console.error("[sync]", error);
    };
    await this.outbox.flush().catch(ignore);
    const work: Promise<unknown>[] = [];
    if (this.boards.activeId && reason !== "start") work.push(this.boards.checkActive());
    if (reason !== "timer" || this.libraryWatchers > 0) {
      work.push(this.library.refresh().catch(ignore), this.stickers.refresh().catch(ignore), this.billing.refresh().catch(ignore));
    }
    await Promise.all(work);
  }

  /**
   * Bring in the library, boards and stickers this device kept before
   * accounts existed (store/legacy.ts). Once per device; the old database is
   * left as it is.
   */
  async importLegacy(read: () => Promise<LegacyData | null> = readLegacyDb, convert: ImageConverter = convertLegacyImage) {
    if (flag(LEGACY_FLAG)) return;
    const data = await read();
    if (!data) return;
    const { ids, rows } = legacyNodes(data.library, this.user.id);
    // On the free plan the server lets the old canvases past its limit while
    // the import is sent; afterwards its rule applies (the most recently
    // edited stay editable). Old canvases go in order of creation, so the
    // newest are the last to arrive.
    await this.db.write(this.outbox.queue([{ end: false, t: "legacy" }]));
    for (const row of rows) this.library.importNode(row);
    const createdAt = new Map(data.library.map((record) => [record.id, record.d?.createdAt ?? 0]));
    const boards = [...data.boards].sort((a, b) => (createdAt.get(a[0]) ?? 0) - (createdAt.get(b[0]) ?? 0));
    for (const [oldId, board] of boards) {
      const id = ids.get(oldId);
      if (!id) continue;
      const set = await legacyBoardRecords(board, convert);
      const patchId = uuidFromName(`${this.user.id}:legacy-patch:${id}:${await sha256Hex(encodePatch(set))}`);
      await this.boards.importBoard(id, set, patchId);
    }
    const stickers = [];
    for (const raw of data.stickers) {
      const sticker = await legacySticker(raw, this.user.id, convert);
      if (!sticker) continue;
      const taken = [...this.stickers.list(), ...stickers];
      if (!(sticker.number > 0) || taken.some((other) => other.number === sticker.number && other.id !== sticker.id)) {
        sticker.number = lowestFreeNumber(taken);
      }
      stickers.push(sticker);
    }
    await this.stickers.importRows(await Promise.all(stickers.map((sticker) => rowOfSticker(sticker))));
    await this.db.write(this.outbox.queue([{ end: true, t: "legacy" }]));
    // Only that it happened: no account id is left behind on the device.
    setFlag(LEGACY_FLAG, "1");
    void this.outbox.flush();
  }

  dispose() {
    this.disposed = true;
    this.outbox.stop();
    this.files.dispose();
  }
}

function flag(key: string): string | null {
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function clearFlag(key: string) {
  try {
    window.localStorage.removeItem(key);
  } catch {
    // Blocked storage: nothing was kept there either.
  }
}

function setFlag(key: string, value: string) {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    // Blocked storage: the import runs again next time; it is idempotent.
  }
}

/** An old picture's data URL through the ordinary import (§10.2). */
const convertLegacyImage: ImageConverter = async (src) => {
  try {
    const blob = await (await fetch(src)).blob();
    return (await importImage(new File([blob], "picture", { type: blob.type }))).file;
  } catch {
    return null;
  }
};

// ── The page's one store ───────────────────────────────────────────────

export type AppState = {
  /** The account's data has been read from the device. */
  accountReady: boolean;
  /** The last attempt to reach the server failed. */
  blocked: "offline" | "auth" | null;
  /** The account's plan (store/billing.ts); null until known. */
  billing: BillingState | null;
  /** Changes the server refused, set aside in the outbox. */
  failed: number;
  /** Old boards from before accounts that the free plan's limit refused. */
  legacyRefused: number;
  /** Changes waiting to be sent. */
  pending: number;
  /** The first look at stored sessions has happened. */
  ready: boolean;
  /** The server ended the session; signing in again resumes it. */
  sessionEnded: boolean;
  user: SessionUser | null;
};

const INITIAL: AppState = {
  accountReady: false,
  billing: null,
  blocked: null,
  failed: 0,
  legacyRefused: 0,
  pending: 0,
  ready: false,
  sessionEnded: false,
  user: null,
};

export class App {
  readonly auth = new Auth();
  readonly remote: SupabaseRemote;
  account: Account | null = null;
  private state: AppState = INITIAL;
  private readonly listeners = new Set<() => void>();
  private opening: string | null = null;

  constructor() {
    this.remote = new SupabaseRemote(supabase());
    forgetOldDeviceIds();
    this.auth.subscribe(() => void this.onAuth());
    this.auth.start();

    const front = () => {
      if (document.visibilityState === "visible") void this.account?.sync("front");
    };
    document.addEventListener("visibilitychange", () => {
      // Hidden may be the last thing a mobile browser tells the page.
      if (document.visibilityState === "hidden") this.account?.boards.saveNow();
      else front();
    });
    window.addEventListener("pagehide", () => this.account?.boards.saveNow());
    window.addEventListener("focus", front);
    window.addEventListener("online", front);
    setInterval(() => {
      if (document.visibilityState === "visible") void this.account?.sync("timer");
    }, CHECK_MS);
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  getState = () => this.state;

  private publish = () => {
    const auth = this.auth.getState();
    const outbox = this.account?.outbox;
    const next: AppState = {
      accountReady: this.account !== null,
      billing: this.account?.billing.state ?? null,
      blocked: outbox?.blocked ?? null,
      failed: outbox?.state.failed ?? 0,
      legacyRefused: this.account?.legacyRefused() ?? 0,
      pending: outbox?.state.pending ?? 0,
      ready: auth.ready,
      sessionEnded: auth.ended,
      user: auth.user,
    };
    const same = (Object.keys(next) as (keyof AppState)[]).every((key) => next[key] === this.state[key]);
    if (!same) this.state = next;
    // Library changes come through here too; listeners read their own data.
    for (const listener of this.listeners) listener();
  };

  private async onAuth() {
    this.remote.accessToken = this.auth.accessToken;
    const user = this.auth.getState().user;
    if (user && (this.account?.user.id === user.id || this.opening === user.id)) {
      this.publish();
      return;
    }
    this.closeAccount();
    this.publish();
    if (!user) return;
    this.opening = user.id;
    const db = await openLocalDb(user.id);
    const device = await acquireDeviceId(db);
    const account = new Account(user, db, this.remote, device, this.publish);
    await account.load();
    if (this.opening !== user.id) {
      account.dispose();
      return;
    }
    this.opening = null;
    this.account = account;
    setFileStore(account.files);
    setStickerBackend(account.stickers);
    this.publish();
    void account
      .importLegacy()
      .catch((error) => console.error("[legacy import]", error))
      .then(() => account.sync("start"));
  }

  private closeAccount() {
    this.opening = null;
    if (!this.account) return;
    this.account.dispose();
    this.account = null;
    setFileStore(null);
    setStickerBackend(null);
  }

  /**
   * Sign out. First sends what is waiting; what cannot be sent is lost with
   * the device's copy, so the caller asks first when `state.pending > 0`.
   *
   * Afterwards nothing of the account is left on the device (a shared
   * computer): see `wipeDevice`. The page is then loaded afresh, so nothing
   * is left in memory either (decoded pictures, object URLs, undo steps).
   */
  /**
   * Before sign-out: saves and sends what can be sent, then answers how many
   * changes this device still holds that the account does not have (waiting,
   * or refused and set aside). They would be lost with the device's copy.
   */
  async unsavedBeforeSignOut(): Promise<number> {
    const account = this.account;
    if (!account) return 0;
    account.boards.saveNow(false);
    await account.outbox.flush().catch(() => {});
    return account.outbox.state.pending + account.outbox.state.failed;
  }

  async signOut() {
    const account = this.account;
    if (account) {
      account.boards.saveNow(false);
      await account.outbox.flush().catch(() => {});
    }
    await this.forgetAccount();
    await this.auth.signOut();
    this.publish();
    reloadApp();
  }

  /** The account was deleted on the server: drop the device's copy and the session. */
  async accountDeleted() {
    await this.forgetAccount();
    await this.auth.signOut();
    this.publish();
    reloadApp();
  }

  private async forgetAccount() {
    const account = this.account;
    // Old boards that were held back and have since been sent are not held any more.
    if (account && account.legacyRefused() === 0) clearFlag(LEGACY_PENDING);
    this.closeAccount();
    if (account) await account.db.destroy();
    clearBoardClipboard();
    await wipeDevice();
  }
}

/**
 * Remove everything the app keeps in this browser except three settings
 * (`KEPT_LOCAL_KEYS`: the Pencil-only setting, the note that old local data
 * was imported, the language):
 * - every account database (`altu-draw:<user id>` in IndexedDB: library,
 *   boards, stickers, **cached picture bytes**, outbox, the device ids), also
 *   those of accounts whose session had only ended;
 * - the pre-accounts database, once its content has been imported;
 * - every other localStorage entry (the session, the remembered user, the
 *   board clipboard, leftovers of earlier versions), sessionStorage, and any
 *   Cache Storage (the app creates none; cleared in case a later version or
 *   an extension did).
 */
export async function wipeDevice() {
  try {
    // Old boards the plan limit held back went with the outbox: forget that
    // the import happened, and keep the old database for the next sign-in.
    const held = window.localStorage.getItem(LEGACY_PENDING) !== null;
    if (held) window.localStorage.removeItem(LEGACY_FLAG);
    const imported = window.localStorage.getItem(LEGACY_FLAG) !== null;
    for (const key of Object.keys(window.localStorage)) {
      // supabase-js removes its own entry when it signs out, just after this.
      if (!KEPT_LOCAL_KEYS.includes(key) && key !== AUTH_STORAGE_KEY) window.localStorage.removeItem(key);
    }
    window.sessionStorage.clear();
    if (typeof indexedDB !== "undefined" && typeof indexedDB.databases === "function") {
      const known = await indexedDB.databases().catch(() => []);
      await Promise.all(
        known
          .map((entry) => entry.name ?? "")
          .filter((name) => name.startsWith(DB_PREFIX) || (imported && name === LEGACY_DB))
          .map(
            (name) =>
              new Promise<void>((resolve) => {
                const request = indexedDB.deleteDatabase(name);
                request.onsuccess = request.onerror = request.onblocked = () => resolve();
              })
          )
      );
    }
    if (typeof caches !== "undefined") {
      for (const name of await caches.keys()) await caches.delete(name);
    }
  } catch {
    // Blocked storage: nothing was kept there either.
  }
}

/** Load the app afresh (after sign-out), dropping everything held in memory. */
function reloadApp() {
  if (typeof window === "undefined" || process.env.NODE_ENV === "test") return;
  window.location.replace(window.location.pathname.startsWith("/c/") ? "/app" : window.location.pathname);
}

let app: App | null = null;

/** The one store for this page. Browser only. */
export function getApp(): App {
  if (!app) {
    app = new App();
    // Development only: the browser checks (web/e2e) read the store through
    // this. The branch is removed from a production build.
    if (process.env.NODE_ENV === "development") {
      const hooks = window as unknown as { __altu?: App; __altuCodec?: unknown };
      hooks.__altu = app;
      // Lets the checks read an exported .acb file back through the codec.
      hooks.__altuCodec = { boardOfRecords, decodeSnapshot, encodeSnapshot };
    }
  }
  return app;
}
