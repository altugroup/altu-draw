// SPDX-License-Identifier: AGPL-3.0-or-later

import { createId } from "../createId";
import { defaultColour, type ShareRole } from "../share/logic";
import { DEFAULT_TUNING, tuningFrom, type RealtimeTuning } from "../sync/realtime";
import type { BoardStore } from "./boards";
import type { LocalDb, Write } from "./local";
import type { Outbox, OutboxEntry } from "./outbox";
import { RemoteError, type NodePatch, type NodeRow } from "./remote";
import type { Profile, ShareRemote } from "./shareRemote";
import type { AbuseReportInsert, BlockedUserRow, BoardAccessJson, SharedWithMeRow } from "./supabase";

/**
 * What other accounts share with this one, and what this account shares
 * (spec/collaboration.md §1.9, §2.14, §8): the Shared with me entries, the
 * shared library rows (kept apart from the account's own tree), the
 * owner's share counts, the profile others see, the service's sharing
 * switch, and the last `board_access` answer per board.
 *
 * Everything is kept on the device (`meta` → "sharing") for offline use.
 * With `app_config.sharing_enabled` off nothing of this is shown.
 */

export type SharedEntry = {
  editedAt: string | null;
  kind: "folder" | "canvas";
  lastOpenedAt: string | null;
  nodeId: string;
  openedAt: string | null;
  ownerColour: number | null;
  ownerId: string;
  ownerName: string | null;
  role: ShareRole;
  sharedAt: string;
  source: "email" | "link";
  state: "ok" | "paused";
  title: string;
};

/** A shared board this account lost access to while it had edits set aside here (§8.1 step 4). */
export type LostBoard = { nodeId: string; ownerName: string | null; title: string };

type Stored = {
  counts: [string, number][];
  enabled: boolean;
  entries: SharedEntry[];
  lost: LostBoard[];
  maxLiveEditors?: number;
  maxMembers: number | null;
  profile: Profile | null;
  rows: NodeRow[];
  tuning: Record<string, unknown>;
};

/** Messages of refused saves that are kept and sent again when access allows (§8.2). */
export const SET_ASIDE_MESSAGES = ["sharing_paused", "board_view_only"];

const entryOf = (row: SharedWithMeRow): SharedEntry => ({
  editedAt: row.edited_at,
  kind: row.kind,
  lastOpenedAt: row.last_opened_at,
  nodeId: row.node_id,
  openedAt: row.opened_at,
  ownerColour: row.owner_colour,
  ownerId: row.owner_id,
  ownerName: row.owner_name,
  role: row.role,
  sharedAt: row.shared_at,
  source: row.source,
  state: row.state,
  title: row.title,
});

export type SharingDeps = {
  boards: BoardStore;
  db: LocalDb;
  onChange: () => void;
  outbox: Outbox;
  remote: ShareRemote;
  userId: string;
};

export class SharingStore {
  enabled = false;
  maxMembers: number | null = 30;
  /** `share_max_live_editors` (§6.1): how many may edit a board at once. */
  maxLiveEditors = 10;
  /** Undefined until read from the server once; null when the account has none. */
  profile: Profile | null | undefined = undefined;
  private tuningRaw: Record<string, unknown> = {};
  private entries: SharedEntry[] = [];
  private rows = new Map<string, NodeRow>();
  private counts = new Map<string, number>();
  private lost: LostBoard[] = [];
  private readonly access = new Map<string, BoardAccessJson>();
  private refreshing: Promise<void> | null = null;
  private readonly listeners = new Set<() => void>();
  /** Bumped on every change (React reads through it). */
  version = 0;

  constructor(private readonly deps: SharingDeps) {}

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  private changed() {
    this.version += 1;
    for (const listener of this.listeners) listener();
    this.deps.onChange();
  }

  async load() {
    const stored = await this.deps.db.get<Stored>("meta", "sharing");
    if (stored) {
      this.enabled = stored.enabled;
      this.maxMembers = stored.maxMembers;
      this.maxLiveEditors = stored.maxLiveEditors ?? 10;
      this.entries = stored.entries ?? [];
      this.rows = new Map((stored.rows ?? []).map((row) => [row.id, row]));
      this.counts = new Map(stored.counts ?? []);
      this.lost = stored.lost ?? [];
      this.profile = stored.profile ?? undefined;
      this.tuningRaw = stored.tuning ?? {};
    }
    this.changed();
  }

  private persist(extra: Write[] = []) {
    const value: Stored = {
      counts: [...this.counts],
      enabled: this.enabled,
      entries: this.entries,
      lost: this.lost,
      maxLiveEditors: this.maxLiveEditors,
      maxMembers: this.maxMembers,
      profile: this.profile ?? null,
      rows: [...this.rows.values()],
      tuning: this.tuningRaw,
    };
    return this.deps.db.write([{ key: "sharing", store: "meta", value }, ...extra]).catch(() => {});
  }

  /** The sharing calls themselves (the share dialog uses them directly). */
  get api(): ShareRemote {
    return this.deps.remote;
  }

  get tuning(): RealtimeTuning {
    return this.enabled ? tuningFrom(this.tuningRaw) : DEFAULT_TUNING;
  }

  /** Take `realtime_tuning` from a `board_access` answer. */
  setTuning(raw: Record<string, unknown> | null) {
    if (raw && JSON.stringify(raw) !== JSON.stringify(this.tuningRaw)) {
      this.tuningRaw = raw;
      void this.persist();
    }
  }

  // ── Reading ──────────────────────────────────────────────────────────

  getEntries = () => this.entries;
  getLost = () => this.lost;

  /** Shares never opened (the pill on the Shared with me link). */
  newCount(): number {
    return this.entries.filter((entry) => entry.openedAt === null).length;
  }

  /** People on an own node (members + pending invites), 0 when not shared. */
  peopleOn = (id: string): number => this.counts.get(id) ?? 0;

  /** The own nodes that have people of their own. */
  sharedOwnNodes = (): string[] => [...this.counts.keys()];

  /** A row of someone else's tree that is shared with this account (not deleted). */
  row(id: string): NodeRow | null {
    const row = this.rows.get(id);
    return row && !row.deleted ? row : null;
  }

  /** Whether the node is someone else's and shared with this account. */
  isShared = (id: string): boolean => this.row(id) !== null || this.entries.some((entry) => entry.nodeId === id);

  /** Deleted in the shared tree (by its owner or an editor): nothing more is saved for it. */
  isDeleted = (id: string): boolean => this.rows.get(id)?.deleted === true;

  ownerOf(id: string): string | null {
    return this.rows.get(id)?.owner_id ?? this.entries.find((entry) => entry.nodeId === id)?.ownerId ?? null;
  }

  entry(id: string): SharedEntry | null {
    return this.entries.find((entry) => entry.nodeId === id) ?? null;
  }

  /** The share root the node is reached through (the nearest entry at or above it), or null. */
  rootOf(id: string): SharedEntry | null {
    const seen = new Set<string>();
    for (let at: string | null = id; at && !seen.has(at); at = this.rows.get(at)?.parent_id ?? null) {
      seen.add(at);
      const entry = this.entry(at);
      if (entry) return entry;
    }
    return null;
  }

  /** The role through the share root (the server's `board_access` is the final word). */
  roleOf(id: string): ShareRole | null {
    return this.access.get(id)?.role === "editor" || this.access.get(id)?.role === "viewer"
      ? (this.access.get(id)!.role as ShareRole)
      : (this.rootOf(id)?.role ?? null);
  }

  /** Whether this account can change things at `id` in the shared tree right now (as far as known). */
  canEdit(id: string): boolean {
    const root = this.rootOf(id);
    return root !== null && root.role === "editor" && root.state === "ok";
  }

  /** The live (not deleted) items directly in a shared folder. */
  childrenOf(folderId: string): NodeRow[] {
    return [...this.rows.values()].filter((row) => row.parent_id === folderId && !row.deleted);
  }

  /** How many live items are directly in a shared folder. */
  countIn(folderId: string): number {
    return this.childrenOf(folderId).length;
  }

  /** The folders from the share root down to `id` (inclusive), never above the root. */
  trail(id: string): NodeRow[] {
    const out: NodeRow[] = [];
    const seen = new Set<string>();
    for (let at: string | null = id; at && !seen.has(at); ) {
      seen.add(at);
      const row = this.row(at);
      if (!row) break;
      out.unshift(row);
      if (this.entry(at)) break;
      at = row.parent_id;
    }
    return out;
  }

  /** Every live node of the shared subtree under `root` (inclusive). */
  subtree(root: string): NodeRow[] {
    const found = new Set([root]);
    for (let grew = true; grew; ) {
      grew = false;
      for (const row of this.rows.values()) {
        if (!row.deleted && row.parent_id && found.has(row.parent_id) && !found.has(row.id)) {
          found.add(row.id);
          grew = true;
        }
      }
    }
    return [...found].map((id) => this.rows.get(id)).filter((row): row is NodeRow => row !== undefined && !row.deleted);
  }

  getAccess(id: string): BoardAccessJson | null {
    return this.access.get(id) ?? null;
  }

  /** Ask the server (`board_access`) and keep the answer. */
  async boardAccessOf(id: string): Promise<BoardAccessJson> {
    const access = await this.deps.remote.boardAccess(id);
    this.setAccess(id, access);
    return access;
  }

  setAccess(id: string, access: BoardAccessJson) {
    const before = JSON.stringify(this.access.get(id) ?? null);
    this.access.set(id, access);
    this.setTuning(access.realtime_tuning);
    if (before !== JSON.stringify(access)) this.changed();
  }

  /** Set-aside saves of a board: refused because of sharing, kept on the device (§8.2). */
  setAsideEntries(boardId: string): OutboxEntry[] {
    return this.deps.outbox
      .failedEntries()
      .filter(
        (entry) =>
          entry.op.t === "patch" &&
          entry.op.boardId === boardId &&
          ((entry.code === "PT403" && SET_ASIDE_MESSAGES.includes(entry.failed ?? "")) || entry.code === "P0002")
      );
  }

  hasSetAside = (boardId: string): boolean => this.setAsideEntries(boardId).length > 0;

  /** The default colour for this account's profile. */
  defaultColour(): number {
    return defaultColour(this.deps.userId);
  }

  // ── Catching up ──────────────────────────────────────────────────────

  /** The service switch, the profile and both share lists. Concurrent calls share one. */
  refresh(): Promise<void> {
    this.refreshing ??= this.reload().finally(() => {
      this.refreshing = null;
    });
    return this.refreshing;
  }

  private async reload() {
    const config = await this.deps.remote.appConfig();
    const was = this.enabled;
    this.enabled = config.sharing_enabled;
    this.maxMembers = config.share_max_members;
    this.maxLiveEditors = config.share_max_live_editors ?? 10;
    this.tuningRaw = config.realtime_tuning ?? {};
    if (!this.enabled) {
      if (was) this.changed();
      await this.persist();
      return;
    }
    const [rows, counts, profile] = await Promise.all([
      this.deps.remote.sharedWithMe(),
      this.deps.remote.ownedShareCounts(),
      this.profile === undefined || this.profile === null ? this.deps.remote.getProfile() : Promise.resolve(this.profile),
    ]);
    this.profile = profile;
    this.counts = new Map(counts.map((row) => [row.node_id, row.people]));
    const before = this.entries;
    this.entries = rows.map(entryOf);
    // A share root that is gone takes its tree with it (§8.1).
    const kept = new Set(this.entries.map((entry) => entry.nodeId));
    const gone = before.filter((entry) => !kept.has(entry.nodeId));
    const writes: Write[] = [];
    for (const entry of gone) writes.push(...this.dropTree(entry.nodeId, entry));
    // Paused shares that are active again send what was set aside.
    for (const entry of this.entries) {
      if (entry.state === "ok" && entry.role === "editor") this.retrySetAside((id) => this.rootOf(id)?.nodeId === entry.nodeId);
    }
    await this.persist(writes);
    this.changed();
  }

  /**
   * The library reload's rows of other owners (RLS returns the shared
   * subtrees too, with tombstones): they replace the shared rows. A board
   * whose row went away or was deleted is dropped from the device.
   */
  takeRows(rows: NodeRow[]) {
    const writes: Write[] = [];
    const next = new Map(rows.map((row) => [row.id, row]));
    // This device's unsent changes to shared rows, put back on top.
    for (const op of this.deps.outbox.pendingOps()) {
      if (op.t === "node-insert" && op.row.owner_id && op.row.owner_id !== this.deps.userId && !next.has(op.row.id)) {
        next.set(op.row.id, op.row);
      }
      if (op.t === "node-update" && next.has(op.id)) next.set(op.id, { ...next.get(op.id)!, ...op.patch });
    }
    for (const [id, old] of this.rows) {
      const now = next.get(id);
      if (old.kind === "canvas" && !old.deleted && (!now || now.deleted)) writes.push(...this.dropBoard(id, null));
    }
    if (JSON.stringify([...this.rows.values()]) === JSON.stringify([...next.values()]) && writes.length === 0) return;
    this.rows = next;
    void this.persist(writes);
    this.changed();
  }

  // ── Losing access (§8.1) ─────────────────────────────────────────────

  /**
   * The writes that drop a shared board from the device: its copy, its
   * outbox entries, its Shared with me entry. With set-aside saves it is
   * kept, closed, as a "Not saved" card instead.
   */
  private dropBoard(id: string, entry: SharedEntry | null): Write[] {
    if (this.hasSetAside(id)) {
      if (!this.lost.some((lost) => lost.nodeId === id)) {
        const row = this.rows.get(id);
        this.lost.push({ nodeId: id, ownerName: entry?.ownerName ?? null, title: entry?.title ?? row?.name ?? "" });
      }
      return [];
    }
    void this.deps.outbox.discard((queued) => "boardId" in queued.op && queued.op.boardId === id);
    this.access.delete(id);
    return [this.deps.boards.dropWrite(id)];
  }

  /** Drop a share root and everything below it that this device holds. */
  private dropTree(root: string, entry: SharedEntry | null): Write[] {
    const writes: Write[] = [];
    const doomed = new Set([root]);
    for (let grew = true; grew; ) {
      grew = false;
      for (const row of this.rows.values()) {
        if (row.parent_id && doomed.has(row.parent_id) && !doomed.has(row.id)) {
          doomed.add(row.id);
          grew = true;
        }
      }
    }
    for (const id of doomed) {
      const row = this.rows.get(id);
      if (!row || row.kind === "canvas") writes.push(...this.dropBoard(id, id === root ? entry : null));
      if (!this.lost.some((lost) => lost.nodeId === id)) this.rows.delete(id);
    }
    return writes;
  }

  /** Access to a board (or a whole share) is gone: drop it now (§8.1). */
  async lose(id: string) {
    const entry = this.rootOf(id) ?? this.entry(id);
    const root = entry && (entry.nodeId === id || entry.kind === "folder") ? entry.nodeId : id;
    const writes = root === id ? this.dropTree(id, entry) : this.dropBoard(id, entry);
    // A board inside a share that is gone on its own: its row goes too (the next reload agrees).
    if (root !== id && !this.lost.some((lost) => lost.nodeId === id)) this.rows.delete(id);
    if (entry && entry.nodeId === root) this.entries = this.entries.filter((other) => other.nodeId !== root);
    await this.persist(writes);
    this.changed();
  }

  // ── Reporting and blocking (§13) ─────────────────────────────────────

  /** The people this account blocked; null until read from the server. */
  blocked: BlockedUserRow[] | null = null;

  /** Send a report (§13.1). Throws the server's refusal (PT429 report_rate_limited) or offline. */
  async report(report: AbuseReportInsert) {
    await this.deps.remote.reportAbuse(report);
  }

  /** Read Settings → Blocked users. */
  async loadBlocked() {
    this.blocked = await this.deps.remote.blockedUsers();
    this.changed();
  }

  isBlocked = (userId: string): boolean => this.blocked?.some((row) => row.user_id === userId) ?? false;

  /**
   * Block someone (§13.2): the server leaves their nodes and removes them
   * from this account's; here their shares are dropped from the device at
   * once, and the lists are read again. `beforeDrop` lets the open board
   * learn first that its access is gone (it then closes as in §8.1).
   */
  async block(userId: string, beforeDrop?: () => Promise<unknown>) {
    await this.deps.remote.blockUser(userId);
    await beforeDrop?.().catch(() => {});
    for (const entry of this.entries.filter((other) => other.ownerId === userId)) await this.lose(entry.nodeId);
    await Promise.all([this.loadBlocked().catch(() => {}), this.refresh().catch(() => {})]);
  }

  async unblock(userId: string) {
    await this.deps.remote.unblockUser(userId);
    this.blocked = (this.blocked ?? []).filter((row) => row.user_id !== userId);
    this.changed();
  }

  /** "Leave" on a share root: the member row goes, then the tree from this device. */
  async leave(nodeId: string) {
    await this.deps.remote.leaveNode(nodeId);
    await this.lose(nodeId);
  }

  /** "Discard" on a Not saved card: the set-aside saves and the board go. */
  async discardLost(nodeId: string) {
    await this.deps.outbox.discard((entry) => "boardId" in entry.op && entry.op.boardId === nodeId);
    this.lost = this.lost.filter((lost) => lost.nodeId !== nodeId);
    const writes = this.entry(nodeId) || this.row(nodeId) ? [] : [this.deps.boards.dropWrite(nodeId)];
    if (!this.entry(nodeId)) this.rows.delete(nodeId);
    await this.persist(writes);
    this.changed();
  }

  /**
   * Send again what was set aside for the nodes `match` names (access is
   * back, §8.2): saves of those boards refused as paused or view-only, and
   * library changes there (create, rename, move, delete) refused as paused.
   */
  retrySetAside(match: (nodeId: string) => boolean) {
    const node = (op: OutboxEntry["op"]): string | null =>
      op.t === "patch" ? op.boardId : op.t === "node-update" ? op.id : op.t === "node-insert" ? (op.row.parent_id ?? op.row.id) : null;
    const setAside = (entry: OutboxEntry) => {
      if (entry.code !== "PT403") return false;
      const at = node(entry.op);
      if (at === null || !match(at)) return false;
      return entry.op.t === "patch" ? SET_ASIDE_MESSAGES.includes(entry.failed ?? "") : entry.failed === "sharing_paused";
    };
    if (!this.deps.outbox.failedEntries().some(setAside)) return;
    void this.deps.outbox.retryFailed(setAside);
  }

  /** A one-off note for the page (a refused change in a shared tree). */
  notice: { key: number; kind: "ownerOnly" } | null = null;

  /** A change only the owner may make was refused and taken back (§3.4). */
  ownerOnlyRefused() {
    this.notice = { key: Date.now(), kind: "ownerOnly" };
    this.changed();
  }

  /** Invites waiting for this account's verified address become memberships (§1.3). */
  redeemInvites(): Promise<number> {
    return this.deps.remote.redeemInvites();
  }

  // ── The profile (§2.1) ───────────────────────────────────────────────

  async saveProfile(profile: Profile) {
    await this.deps.remote.saveProfile(profile);
    this.profile = profile;
    await this.persist();
    this.changed();
  }

  /** The profile from the server when not known yet (null: none). */
  async ensureProfile(): Promise<Profile | null> {
    if (this.profile) return this.profile;
    try {
      this.profile = await this.deps.remote.getProfile();
      await this.persist();
      this.changed();
    } catch (error) {
      if (!(error instanceof RemoteError)) throw error;
    }
    return this.profile ?? null;
  }

  // ── Changing a shared tree (§1.8, §2.14) ─────────────────────────────

  private apply(id: string, patch: NodePatch) {
    const row = this.rows.get(id);
    if (!row) return;
    const next = { ...row, ...patch, updated_at: new Date().toISOString() };
    this.rows.set(id, next);
    const writes = this.deps.outbox.queue([{ id, patch, t: "node-update" }]);
    void this.persist(writes).then(() => this.deps.outbox.flush());
    this.changed();
  }

  /** A board or folder made inside a shared folder: owned by the folder's owner. */
  create(kind: "folder" | "canvas", name: string, parentId: string): string | null {
    const parent = this.row(parentId);
    if (!parent || parent.kind !== "folder" || !parent.owner_id) return null;
    const id = createId();
    const now = new Date().toISOString();
    const last = this.childrenOf(parentId).reduce((max, row) => Math.max(max, row.sort_order), 0);
    const row: NodeRow = {
      created_at: now,
      deleted: false,
      id,
      kind,
      name,
      owner_id: parent.owner_id,
      parent_id: parentId,
      sort_order: last + 1,
      updated_at: now,
    };
    this.rows.set(id, row);
    const writes = [
      ...(kind === "canvas" ? [this.deps.boards.createWrite(id)] : []),
      ...this.deps.outbox.queue([{ row, t: "node-insert" }]),
    ];
    void this.persist(writes).then(() => this.deps.outbox.flush());
    this.changed();
    return id;
  }

  rename(id: string, name: string) {
    if (this.row(id) && !this.entry(id)) this.apply(id, { name });
  }

  /** Move within the shared tree (members never move items out of it). */
  move(id: string, parentId: string) {
    if (this.row(id) && !this.entry(id) && this.row(parentId)?.kind === "folder") this.apply(id, { parent_id: parentId });
  }

  /** To the owner's Recently deleted, with everything inside (marked row by row). */
  remove(id: string) {
    if (!this.row(id) || this.entry(id)) return;
    const writes: Write[] = [];
    const now = new Date().toISOString();
    for (const row of this.subtree(id)) {
      this.rows.set(row.id, { ...row, deleted: true, deleted_at: now, updated_at: now });
      if (row.kind === "canvas") writes.push(this.deps.boards.dropWrite(row.id));
      writes.push(...this.deps.outbox.queue([{ id: row.id, patch: { deleted: true }, t: "node-update" }]));
    }
    void this.persist(writes).then(() => this.deps.outbox.flush());
    this.changed();
  }

  /** Drop the account's local view of what it shares and is shared (sign-out wipes the database anyway). */
  clear() {
    this.entries = [];
    this.rows.clear();
    this.counts.clear();
    this.access.clear();
    this.blocked = null;
    this.changed();
  }
}
