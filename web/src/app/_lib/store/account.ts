// SPDX-License-Identifier: AGPL-3.0-or-later

import { setFileStore } from "../board/files";
import { importImage } from "../board/imports/images";
import { deflateMessage } from "../codec/compress";
import { decodeSnapshot, encodePatch, encodeSnapshot } from "../codec/message";
import { boardOfRecords } from "../codec/records";
import { setColourBackend } from "../colours";
import { clearBoardClipboard, lowestFreeNumber, setStickerBackend } from "../stickers";
import { openPaywall } from "../ui/dialogs";
import { Auth, type SessionUser, type SignInProblem } from "./auth";
import { BillingStore } from "./billing";
import { BoardStore } from "./boards";
import { sha256Hex, uuidFromName } from "./bytes";
import { acquireDeviceId, forgetOldDeviceIds } from "./device";
import { AccountFiles } from "./files";
import { LEGACY_DB, legacyBoardRecords, legacyNodes, legacySticker, readLegacyDb, type ImageConverter, type LegacyData } from "./legacy";
import { LibraryStore } from "./library";
import { LiveBoard } from "./liveBoard";
import { DB_PREFIX, openLocalDb, type LocalDb } from "./local";
import { Outbox, type OutboxOp } from "./outbox";
import { PLAN_LIMIT_CODE, READ_ONLY_CODE, RemoteError, SupabaseRemote, type BillingState, type Remote } from "./remote";
import { PreferencesStore } from "./preferences";
import { CommentsStore } from "./comments";
import { noShareRemote, SupabaseShareRemote, type ShareRemote } from "./shareRemote";
import { SET_ASIDE_MESSAGES, SharingStore } from "./sharing";
import { SupabaseRealtimeTransport } from "../sync/realtimeSupabase";
import type { RealtimeTransport } from "../sync/realtime";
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
export const KEPT_LOCAL_KEYS = ["canvas.pencilOnly", "canvas.importLayout", "canvas.lastBackground", LEGACY_FLAG, "altu-draw.lang"];

export class Account {
  readonly outbox: Outbox;
  readonly files: AccountFiles;
  readonly boards: BoardStore;
  readonly library: LibraryStore;
  readonly stickers: StickerStore;
  /** The account's quick colours and "My colours" (spec §9.3). */
  readonly preferences: PreferencesStore;
  readonly billing: BillingStore;
  /** Shared boards and folders (spec/collaboration.md); hidden while the service has sharing off. */
  readonly sharing: SharingStore;
  /** The open board's access and live channel. */
  readonly live: LiveBoard;
  /** Comment pins of the open board (collaboration §7.6). */
  readonly comments: CommentsStore;
  /** Pages showing the library: it is reloaded on the 30 s timer for them. */
  libraryWatchers = 0;
  private disposed = false;

  constructor(
    readonly user: SessionUser,
    readonly db: LocalDb,
    readonly remote: Remote,
    readonly device: string,
    private readonly onChange: () => void,
    options: { shareRemote?: ShareRemote; transport?: RealtimeTransport | null } = {}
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
      gapWaitMs: () => this.sharing.tuning.GAP_WAIT_MS,
      isDeleted: (id) => this.library.isDeleted(id) || this.sharing.isDeleted(id),
      isReadOnly: (id) => this.billing.isReadOnly(id) || this.sharedReadOnly(id),
      outbox: this.outbox,
      ownsBoard: (id) => !this.sharing.isShared(id),
      remote,
      onMerged: (id, ids) => this.live.merged(id, ids),
      uploadDelay: () => this.live.uploadDelay(),
    });
    this.library = new LibraryStore({
      boards: this.boards,
      db,
      files: this.files,
      isReadOnly: (id) => this.billing.isReadOnly(id),
      onChange,
      onForeignRows: (rows) => this.sharing.takeRows(rows),
      outbox: this.outbox,
      ownerId: user.id,
      remote,
    });
    this.sharing = new SharingStore({
      boards: this.boards,
      db,
      onChange,
      outbox: this.outbox,
      remote: options.shareRemote ?? noShareRemote,
      userId: user.id,
    });
    this.live = new LiveBoard({
      boards: this.boards,
      device,
      isForeign: (id) => this.sharing.isShared(id),
      isShared: (id) => this.sharing.isShared(id) || this.ownShared(id),
      sharing: this.sharing,
      transport: options.transport ?? null,
      userId: user.id,
    });
    const shareRemote = options.shareRemote ?? null;
    this.comments = new CommentsStore({
      boards: this.boards,
      isOwner: (id) => !this.sharing.isShared(id),
      isShared: (id) => this.sharing.isShared(id) || this.ownShared(id),
      remote: () => shareRemote,
      selfName: () => this.sharing.profile?.displayName ?? null,
      userId: user.id,
    });
    // Pictures of a shared board live in its owner's folder (§2.12).
    this.files.boardOwner = (id) => this.sharing.ownerOf(id) ?? user.id;
    this.files.otherFolders = () => {
      const open = this.boards.activeId;
      const owner = open ? this.sharing.ownerOf(open) : null;
      return owner && owner !== user.id ? [owner] : [];
    };
    this.stickers = new StickerStore(db, remote, this.outbox);
    this.preferences = new PreferencesStore(db, remote, this.outbox);
  }

  async load() {
    await this.outbox.load();
    await Promise.all([this.library.load(), this.stickers.load(), this.preferences.load(), this.billing.load(), this.sharing.load()]);
  }

  /**
   * Open a canvas — the account's own or one shared with it — for as long
   * as the page shows it: the board store's copy, and the board's access
   * and live channel.
   */
  openBoard(id: string): { board: ReturnType<BoardStore["open"]>["board"]; release: () => void } {
    const opened = this.boards.open(id);
    this.live.open(id);
    this.comments.open(id);
    return {
      board: opened.board,
      release: () => {
        opened.release();
        if (this.live.boardId === id) this.live.close();
        if (this.comments.boardId === id) this.comments.close();
      },
    };
  }

  /** A board shared with this account that it may not change now: a viewer's, or paused (§1.1, §3.2). */
  sharedReadOnly(id: string): boolean {
    if (!this.sharing.isShared(id)) return false;
    const access = this.sharing.getAccess(id);
    if (access) return access.role === "viewer" || access.state !== "ok";
    const root = this.sharing.rootOf(id);
    return root !== null && (root.role === "viewer" || root.state === "paused");
  }

  /** One of the account's own boards that has people on it, directly or through a folder above. */
  ownShared(id: string): boolean {
    if (!this.sharing.enabled) return false;
    const seen = new Set<string>();
    for (let at: string | null = id; at && !seen.has(at); at = this.library.get(at)?.parentId ?? null) {
      seen.add(at);
      if (this.sharing.peopleOn(at) > 0) return true;
    }
    return false;
  }

  /**
   * The server refused a change for good. A plan limit shows the paywall:
   * a new canvas stays on this device, held until there is room for it; a
   * restore from the Trash is undone.
   */
  private refused(op: OutboxOp, code: string | undefined) {
    const message = this.outbox.failedEntries().find((entry) => entry.op === op)?.failed ?? "";
    // A shared board or folder (spec/collaboration.md §8.2): a save refused
    // because sharing is paused or this account may only view is kept and
    // sent again when access allows; one refused because access is gone
    // makes the device ask the server, then drop or keep the board.
    if (code === READ_ONLY_CODE && SET_ASIDE_MESSAGES.includes(message)) {
      if (op.t === "patch" && op.boardId === this.live.boardId) void this.live.refresh().catch(() => {});
      void this.sharing.refresh().catch(() => {});
      return;
    }
    if (code === READ_ONLY_CODE && message === "owner_only") {
      // Only the owner may do that: the change is taken back (§3.4).
      void this.outbox.discard((entry) => entry.op === op).then(() => this.library.refresh().catch(() => {}));
      this.sharing.ownerOnlyRefused();
      return;
    }
    if (code === "P0002" && op.t === "patch" && this.sharing.isShared(op.boardId)) {
      if (op.boardId === this.live.boardId) void this.live.refresh().catch(() => {});
      else void this.sharing.refresh().catch(() => {});
      return;
    }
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
      case "preferences":
        return this.remote.upsertPreferences(op.row);
      case "patch": {
        const packed = await deflateMessage(op.body);
        const seq = await this.remote.appendPatch(op.boardId, op.patchId, packed);
        // Others on the board hear of it at once (§4.3); a retry answered
        // with an older seq is not broadcast.
        void this.boards.patchSent(op.boardId, seq, packed.length).then((fresh) => {
          if (fresh) this.live.stored(op.boardId, seq, packed);
        });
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
    if (reason === "front") this.live.wake();
    await this.outbox.flush().catch(ignore);
    const work: Promise<unknown>[] = [];
    if (this.boards.activeId && reason !== "start") work.push(this.live.check(reason));
    if (reason !== "timer" || this.libraryWatchers > 0) {
      work.push(this.library.refresh().catch(ignore), this.stickers.refresh().catch(ignore), this.preferences.refresh().catch(ignore), this.billing.refresh().catch(ignore));
      work.push(this.syncSharing(reason).catch(ignore));
    }
    await Promise.all(work);
  }

  /**
   * The sharing side of a catch-up: the service switch and both share
   * lists; after sign-in, on start and on coming to the front, invites
   * waiting for this address are redeemed (§1.3).
   */
  private async syncSharing(reason: "start" | "front" | "timer") {
    await this.sharing.refresh();
    if (!this.sharing.enabled || reason === "timer") return;
    const redeemed = await this.sharing.redeemInvites();
    if (redeemed > 0) await Promise.all([this.sharing.refresh(), this.library.refresh()]);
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
    this.live.close();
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
  /** A sign-in with Apple or Google that did not work. */
  signInProblem: SignInProblem | null;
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
  signInProblem: null,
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
      this.account?.live.visibility(document.visibilityState === "visible");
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
      signInProblem: auth.problem,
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
    const client = supabase();
    const account: Account = new Account(user, db, this.remote, device, this.publish, {
      shareRemote: new SupabaseShareRemote(client, () => this.auth.getState().user?.id ?? null),
      transport: new SupabaseRealtimeTransport(client),
    });
    await account.load();
    if (this.opening !== user.id) {
      account.dispose();
      return;
    }
    this.opening = null;
    this.account = account;
    setFileStore(account.files);
    setStickerBackend(account.stickers);
    setColourBackend(account.preferences);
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
    setColourBackend(null);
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
 * Remove everything the app keeps in this browser except five settings
 * (`KEPT_LOCAL_KEYS`: the Pencil-only setting, the page layout for imports,
 * the last board background chosen,
 * the note that old local data was imported, the language):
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
