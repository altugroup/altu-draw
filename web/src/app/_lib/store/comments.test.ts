// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import type { BoardComment, CommentRecord } from "../board/comments";
import type { BoardRecord } from "../codec/types";
import type { BoardStore } from "./boards";
import { CommentsStore } from "./comments";
import type { CommentAuthorRow, ShareRemote } from "./shareRemote";

/** The part of the board store comments use: records kept in a map, a stamp per write. */
function fakeBoards() {
  const records = new Map<string, BoardRecord>();
  const listeners = new Set<() => void>();
  let clock = 0;
  const notify = () => {
    for (const listener of listeners) listener();
  };
  const boards = {
    commentRecords: () => [...records.values()],
    deleteComments: (_id: string, ids: string[]) => {
      for (const id of ids) records.set(id, { c: ++clock, id, p: 1 } as unknown as BoardRecord);
      notify();
      return true;
    },
    putComment: (_id: string, comment: BoardComment) => {
      const old = records.get(comment.id) as CommentRecord | undefined;
      clock += 1;
      records.set(comment.id, { c: clock, d: comment, id: comment.id, k: "comment", oc: old?.oc ?? clock, op: 1, p: 1 } as unknown as BoardRecord);
      notify();
      return true;
    },
    subscribeComments: (listener: () => void) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
  };
  return { boards: boards as unknown as BoardStore, records };
}

const TOKEN_ME = "11111111-1111-4111-8111-111111111111";
const TOKEN_ANN = "22222222-2222-4222-8222-222222222222";
const TOKEN_GONE = "33333333-3333-4333-8333-333333333333";

function fakeRemote(rows: CommentAuthorRow[], people: { user_id: string; display_name: string; colour: number; role: string; status: string }[]) {
  const calls = { authors: 0, token: 0 };
  const remote = {
    authorToken: async () => {
      calls.token += 1;
      return TOKEN_ME;
    },
    commentAuthors: async () => {
      calls.authors += 1;
      return rows;
    },
    nodePeople: async () => people,
  };
  return { calls, remote: remote as unknown as ShareRemote };
}

const flush = async () => {
  for (let i = 0; i < 5; i += 1) await Promise.resolve();
};

function make(options: { owner?: boolean; shared?: boolean; remote?: ShareRemote | null; storage?: Map<string, string> } = {}) {
  const { boards, records } = fakeBoards();
  let now = 1_700_000_000_000;
  const storage = options.storage ?? new Map<string, string>();
  const store = new CommentsStore({
    boards,
    isOwner: () => options.owner ?? true,
    isShared: () => options.shared ?? false,
    now: () => (now += 1000),
    remote: () => options.remote ?? null,
    selfName: () => "Me",
    storage: { getItem: (key) => storage.get(key) ?? null, setItem: (key, value) => void storage.set(key, value) },
    userId: "me",
  });
  return { records, storage, store };
}

describe("CommentsStore (§7.6)", () => {
  it("adds a pin, replies, resolves, edits and deletes a whole thread", async () => {
    const { records, store } = make();
    store.open("b");
    const root = store.add({ x: 10, y: 20 }, "  Check this  ")!;
    const reply = store.reply(root, "Agreed")!;
    expect(store.threads()).toHaveLength(1);
    const [thread] = store.threads();
    expect(thread.root.d).toMatchObject({ anchor: { x: 10, y: 20 }, author: "", resolved: false, root: null, text: "Check this" });
    expect(thread.replies.map((r) => r.d.text)).toEqual(["Agreed"]);
    expect(store.setResolved(root, true)).toBe(true);
    expect(store.threads()[0].resolved).toBe(true);
    expect(store.setResolved(reply, true)).toBe(false);
    expect(store.edit(reply, "Agreed!")).toBe(true);
    expect(store.threads()[0].replies[0].d).toMatchObject({ edited: true, text: "Agreed!" });
    expect(store.remove(root)).toBe(true);
    expect(store.threads()).toEqual([]);
    expect([...records.values()].every((r) => !("d" in r))).toBe(true);
  });

  it("refuses empty and too long text", () => {
    const { store } = make();
    store.open("b");
    expect(store.add({ x: 0, y: 0 }, "   ")).toBeNull();
    expect(store.add({ x: 0, y: 0 }, "x".repeat(2001))).toBeNull();
    expect(store.add({ x: 0, y: 0 }, "x".repeat(2000))).not.toBeNull();
  });

  it("writes with this account's author token once it has one, and keeps it per board and account", async () => {
    const { remote, calls } = fakeRemote([], []);
    const storage = new Map<string, string>();
    const { store } = make({ remote, shared: true, storage });
    store.open("b");
    await flush();
    expect(storage.get("altu.authorToken.me.b")).toBe(TOKEN_ME);
    const id = store.add({ x: 1, y: 1 }, "Hi")!;
    expect(store.threads()[0].root.d.author).toBe(TOKEN_ME);
    expect(store.threads()[0].root.id).toBe(id);
    expect(store.author(TOKEN_ME)).toMatchObject({ kind: "self", name: "Me" });
    // Another open reads the cached token: no second call.
    const second = make({ remote, shared: true, storage }).store;
    second.open("b");
    await flush();
    expect(calls.token).toBe(1);
  });

  it("names authors still on the board; a deleted or removed account is a Former member", async () => {
    const { remote } = fakeRemote(
      [
        { colour: 4, display_name: "Ann", token: TOKEN_ANN, user_id: "ann" },
        { colour: 2, display_name: "Removed", token: "44444444-4444-4444-8444-444444444444", user_id: "rex" },
      ],
      [
        { colour: 7, display_name: "Ann Lind", role: "editor", status: "member", user_id: "ann" },
        { colour: 1, display_name: "Me", role: "owner", status: "member", user_id: "me" },
      ]
    );
    const { store } = make({ remote, shared: true });
    store.open("b");
    await flush();
    expect(store.author(TOKEN_ANN)).toEqual({ colour: 7, kind: "person", name: "Ann Lind" });
    expect(store.author(TOKEN_GONE)).toEqual({ colour: null, kind: "former", name: null });
    expect(store.author("44444444-4444-4444-8444-444444444444").kind).toBe("former");
    expect(store.author("").kind).toBe("former");
  });

  it("on an unshared board, a comment with no author is this account's", () => {
    const { store } = make({ shared: false });
    store.open("b");
    expect(store.author("")).toMatchObject({ kind: "self", name: "Me" });
  });

  it("permissions (§7.6.4): anyone who can edit adds, replies and resolves; only the author edits; the author or owner deletes", async () => {
    const { remote } = fakeRemote([{ colour: 4, display_name: "Ann", token: TOKEN_ANN, user_id: "ann" }], []);
    const editor = make({ owner: false, remote, shared: true }).store;
    editor.open("b");
    await flush();
    expect(editor.allowed("add", true)).toBe(true);
    expect(editor.allowed("add", false)).toBe(false);
    expect(editor.allowed("resolve", true, TOKEN_ANN)).toBe(true);
    expect(editor.allowed("edit", true, TOKEN_ANN)).toBe(false);
    expect(editor.allowed("delete", true, TOKEN_ANN)).toBe(false);
    expect(editor.allowed("edit", true, TOKEN_ME)).toBe(true);
    expect(editor.allowed("delete", true, TOKEN_ME)).toBe(true);
    const owner = make({ owner: true, remote, shared: true }).store;
    owner.open("b");
    await flush();
    expect(owner.allowed("delete", true, TOKEN_ANN)).toBe(true);
    expect(owner.allowed("edit", true, TOKEN_ANN)).toBe(false);
  });

  it("works offline with no share API: comments go without an author", () => {
    const { store } = make({ remote: null });
    store.open("b");
    store.add({ x: 0, y: 0 }, "Offline");
    expect(store.threads()[0].root.d.author).toBe("");
  });
});
