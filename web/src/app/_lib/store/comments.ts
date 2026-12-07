// SPDX-License-Identifier: AGPL-3.0-or-later

import { authorName, commentAllowed, threadIds, threadsOf, validText, type BoardComment, type CommentAction, type Thread } from "../board/comments";
import { randomId } from "../codec/ids";
import type { BoardStore } from "./boards";
import type { CommentAuthorRow, ShareRemote } from "./shareRemote";
import type { NodePersonRow } from "./supabase";

/**
 * Comment pins of the open board (spec/collaboration.md §7.6): the threads
 * (from the board's records), writing and deleting comments through the
 * board store, this account's author token on the board, and the names
 * shown for authors (§7.6.2: token → account through `comment_authors`,
 * shown only while `node_people` still lists that account; else "Former
 * member"). Pins are free and work on every board.
 */

export type CommentsDeps = {
  boards: BoardStore;
  /** The share API (author tokens and names); null where there is none. */
  remote: () => ShareRemote | null;
  /** Whether anyone else is on the board (it is shared, or someone else's). */
  isShared: (boardId: string) => boolean;
  /** Whether this account owns the board. */
  isOwner: (boardId: string) => boolean;
  /** This account's display name, or null without a profile. */
  selfName: () => string | null;
  now?: () => number;
  storage?: Pick<Storage, "getItem" | "setItem"> | null;
  userId: string;
};

export type AuthorShown = { colour: number | null; kind: "self" | "person" | "former"; name: string | null };

/** How long before asking `comment_authors` again for a token it did not resolve. */
const AUTHORS_RETRY_MS = 5000;

export class CommentsStore {
  boardId: string | null = null;
  private token: string | null = null;
  private authors = new Map<string, CommentAuthorRow>();
  private people = new Map<string, { colour: number | null; name: string }>();
  private authorsAt = -Infinity;
  private loading = false;
  private offBoards: (() => void) | null = null;
  private readonly listeners = new Set<() => void>();
  /** Bumped on every change (React reads it). */
  version = 0;
  private cache: { threads: Thread[]; version: number } | null = null;

  constructor(private readonly deps: CommentsDeps) {}

  private get now() {
    return this.deps.now ?? Date.now;
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  getVersion = () => this.version;

  private changed() {
    this.version += 1;
    this.cache = null;
    for (const listener of this.listeners) listener();
  }

  private storageKey(boardId: string) {
    return `altu.authorToken.${this.deps.userId}.${boardId}`;
  }

  private get storage() {
    if (this.deps.storage !== undefined) return this.deps.storage;
    try {
      return typeof window === "undefined" ? null : window.localStorage;
    } catch {
      return null;
    }
  }

  /** The board opened: learn this account's token and the authors (online; offline later). */
  open(boardId: string) {
    if (this.boardId === boardId) return;
    this.close();
    this.boardId = boardId;
    this.token = this.storage?.getItem(this.storageKey(boardId)) ?? null;
    this.offBoards = this.deps.boards.subscribeComments(() => {
      this.changed();
      // A token nobody has resolved yet (someone new commented): ask again.
      if (this.threads().some((thread) => [thread.root, ...thread.replies].some((c) => c.d.author !== "" && c.d.author !== this.token && !this.authors.has(c.d.author)))) {
        void this.loadAuthors();
      }
    });
    void this.ensureToken();
    void this.loadAuthors(true);
    this.changed();
  }

  close() {
    this.offBoards?.();
    this.offBoards = null;
    this.boardId = null;
    this.token = null;
    this.authors = new Map();
    this.people = new Map();
    this.authorsAt = -Infinity;
    this.changed();
  }

  /** Ask for this account's token on the open board if it has none (needs edit access; failures pass). */
  async ensureToken(): Promise<string | null> {
    const boardId = this.boardId;
    const remote = this.deps.remote();
    if (!boardId || this.token || !remote) return this.token;
    try {
      const token = await remote.authorToken(boardId);
      if (this.boardId !== boardId || !token) return this.token;
      this.token = token;
      this.storage?.setItem(this.storageKey(boardId), token);
      this.changed();
    } catch {
      // A viewer, offline, or no account on the server yet: comments go without an author until it works.
    }
    return this.token;
  }

  /** Read `comment_authors` (and, on a shared board, `node_people`) again, at most every 5 s unless forced. */
  async loadAuthors(force = false) {
    const boardId = this.boardId;
    const remote = this.deps.remote();
    if (!boardId || !remote || this.loading) return;
    if (!force && this.now() - this.authorsAt < AUTHORS_RETRY_MS) return;
    this.loading = true;
    this.authorsAt = this.now();
    try {
      const shared = this.deps.isShared(boardId);
      const [rows, people] = await Promise.all([
        remote.commentAuthors(boardId),
        shared ? remote.nodePeople(boardId) : Promise.resolve([] as NodePersonRow[]),
      ]);
      if (this.boardId !== boardId) return;
      this.authors = new Map(rows.map((row) => [row.token, row]));
      this.people = new Map();
      for (const row of people) {
        if (!row.user_id || (row.status !== "member" && row.role !== "owner")) continue;
        this.people.set(row.user_id, { colour: row.colour, name: row.display_name ?? "" });
      }
      this.changed();
    } catch {
      // Offline: names come later.
    } finally {
      this.loading = false;
    }
  }

  /** The threads of the open board (§7.6.3). */
  threads(): Thread[] {
    if (this.cache && this.cache.version === this.version) return this.cache.threads;
    const threads = this.boardId ? threadsOf(this.deps.boards.commentRecords(this.boardId)) : [];
    this.cache = { threads, version: this.version };
    return threads;
  }

  /** The name and colour shown for an author token (§7.6.2). */
  author(token: string): AuthorShown {
    const boardId = this.boardId;
    const shared = boardId ? this.deps.isShared(boardId) : false;
    if (token !== "" && token === this.token) return { colour: null, kind: "self", name: this.deps.selfName() };
    const row = token === "" ? undefined : this.authors.get(token);
    if (row && row.user_id === this.deps.userId) return { colour: null, kind: "self", name: this.deps.selfName() };
    const people = new Map<string, { name: string }>();
    if (row) {
      const person = shared ? this.people.get(row.user_id) : undefined;
      if (person) people.set(token, person);
    }
    const shown = authorName(token, { people, self: this.token, selfName: this.deps.selfName(), shared });
    if (shown.kind === "person" && row) return { colour: this.people.get(row.user_id)?.colour ?? row.colour, kind: "person", name: shown.name };
    return { colour: null, kind: shown.kind, name: shown.name };
  }

  /**
   * Report comment… (§13.1): offered on a shared board for a comment this
   * account did not write. `userId` is the account its token resolves to
   * (a client-written claim, §12), or null.
   */
  reportable(token: string): { userId: string | null } | null {
    const boardId = this.boardId;
    if (!boardId || !this.deps.isShared(boardId)) return null;
    if (this.author(token).kind === "self") return null;
    const row = token === "" ? undefined : this.authors.get(token);
    return { userId: row && row.user_id !== this.deps.userId ? row.user_id : null };
  }

  /** Whether this device may do `action` on a comment by `author` (§7.6.4). */
  allowed(action: CommentAction, writable: boolean, author?: string): boolean {
    const boardId = this.boardId;
    if (!boardId) return false;
    // A token the server resolves to this account counts as its own (a token from another device's cache, say).
    const own = author !== undefined && author !== "" && this.authors.get(author)?.user_id === this.deps.userId;
    return commentAllowed({
      action,
      ...(author !== undefined ? { author } : {}),
      owner: this.deps.isOwner(boardId),
      self: own ? author : this.token,
      shared: this.deps.isShared(boardId),
      writable,
    });
  }

  private record(id: string) {
    if (!this.boardId) return null;
    for (const thread of this.threads()) {
      if (thread.root.id === id) return thread.root;
      const reply = thread.replies.find((r) => r.id === id);
      if (reply) return reply;
    }
    return null;
  }

  /** Post a new pin at a board point. Returns its id, or null (text not allowed, no board). */
  add(anchor: { x: number; y: number }, text: string): string | null {
    const boardId = this.boardId;
    const value = validText(text);
    if (!boardId || value === null) return null;
    const id = randomId();
    const comment: BoardComment = { anchor: { x: anchor.x, y: anchor.y }, at: Math.round(this.now()), author: this.token ?? "", edited: false, id, resolved: false, root: null, text: value };
    return this.deps.boards.putComment(boardId, comment) ? id : null;
  }

  reply(rootId: string, text: string): string | null {
    const boardId = this.boardId;
    const value = validText(text);
    if (!boardId || value === null || !this.record(rootId)) return null;
    const id = randomId();
    const comment: BoardComment = { anchor: null, at: Math.round(this.now()), author: this.token ?? "", edited: false, id, resolved: false, root: rootId, text: value };
    return this.deps.boards.putComment(boardId, comment) ? id : null;
  }

  edit(id: string, text: string): boolean {
    const record = this.record(id);
    const value = validText(text);
    if (!this.boardId || !record || value === null) return false;
    if (value === record.d.text) return true;
    return this.deps.boards.putComment(this.boardId, { ...record.d, edited: true, text: value });
  }

  setResolved(rootId: string, resolved: boolean): boolean {
    const record = this.record(rootId);
    if (!this.boardId || !record || record.d.root !== null || record.d.resolved === resolved) return false;
    return this.deps.boards.putComment(this.boardId, { ...record.d, resolved });
  }

  /** Delete a reply, or a whole thread when `id` is a root. */
  remove(id: string): boolean {
    const record = this.record(id);
    if (!this.boardId || !record) return false;
    const ids = record.d.root === null ? threadIds(id, this.deps.boards.commentRecords(this.boardId)) : [id];
    return this.deps.boards.deleteComments(this.boardId, ids);
  }
}
