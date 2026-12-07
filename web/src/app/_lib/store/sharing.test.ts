// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { FakeRemote, FakeServer } from "../../../test/store/fakeRemote";
import { emptyBoard, type Board, type Stroke } from "../board/types";
import type { BoardChannel, ChannelHandlers, ChannelState, PresenceState, RealtimeTransport } from "../sync/realtime";
import { Account } from "./account";
import type { ActiveBoardHandlers } from "./boards";
import { toBase64 } from "./bytes";
import { MemoryDb } from "./local";
import { noShareRemote, type ShareRemote } from "./shareRemote";
import { SharingStore } from "./sharing";
import type { BoardAccessJson, SharedWithMeRow } from "./supabase";

const ANN = { email: "ann@example.test", id: "11111111-1111-4111-8111-111111111111" };
const BOB = { email: "bob@example.test", id: "22222222-2222-4222-8222-222222222222" };

let nextId = 0;
const stroke = (x = 0): Stroke => ({
  brush: "pen",
  color: "#ffffff",
  geometry: { from: { x, y: 0 }, kind: "line", to: { x: x + 10, y: 10 } },
  id: (++nextId).toString(16).padStart(16, "0"),
  opacity: 1,
  precision: 3,
  width: 2,
});

/** A share remote answering from fields the test sets. */
function fakeShare(overrides: Partial<ShareRemote> & { access?: () => BoardAccessJson }) {
  const calls: string[] = [];
  const share = new Proxy({} as ShareRemote, {
    get(_, name: string) {
      if (name === "then") return undefined;
      return async (...args: unknown[]) => {
        calls.push(name);
        if (name === "boardAccess" && overrides.access) return overrides.access();
        const own = (overrides as Record<string, unknown>)[name];
        if (typeof own === "function") return (own as (...a: unknown[]) => unknown)(...args);
        switch (name) {
          case "appConfig":
            return { realtime_tuning: { GAP_WAIT_MS: 20 }, share_max_live_editors: 30, share_max_members: 30, sharing_enabled: true };
          case "getProfile":
            return { colour: 1, displayName: "Someone" };
          case "sharedWithMe":
          case "ownedShareCounts":
            return [];
          case "redeemInvites":
            return 0;
          default:
            return (noShareRemote as unknown as Record<string, (...a: unknown[]) => unknown>)[name](...args);
        }
      };
    },
  });
  return { calls, share };
}

/** A transport that joins at once and records what is sent. */
class FakeTransport implements RealtimeTransport {
  joins: { handlers: ChannelHandlers; topic: string }[] = [];
  sent: { event: string; payload: object }[] = [];
  join(topic: string, _presence: PresenceState, handlers: ChannelHandlers): BoardChannel {
    this.joins.push({ handlers, topic });
    const transport = this;
    const channel = {
      state: "joining" as ChannelState,
      leave() {
        channel.state = "closed";
      },
      peers: () => [],
      refreshToken() {},
      send(event: string, payload: object) {
        transport.sent.push({ event, payload });
      },
      track() {},
      topic,
    };
    queueMicrotask(() => {
      channel.state = "joined";
      handlers.onState("joined");
    });
    return channel as BoardChannel;
  }
  get last() {
    return this.joins.at(-1)!;
  }
}

const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms));

async function settle(account: Account) {
  for (let i = 0; i < 3; i += 1) {
    await account.outbox.flush();
    for (const id of account.library.getItems().map((item) => item.id)) await account.boards.idle(id);
    if (account.boards.activeId) await account.boards.idle(account.boards.activeId);
    await tick();
  }
}

/** Ann shares folder F (with board C inside) with Bob, who can edit. */
async function sharedFolder(access: Partial<BoardAccessJson> = {}) {
  const server = new FakeServer();
  const annShare = fakeShare({});
  const ann = new Account(ANN, new MemoryDb(), new FakeRemote(server, ANN.id), "00000000000000aa", () => {}, { shareRemote: annShare.share });
  await ann.load();
  const folder = ann.library.create("folder", "Course", null);
  const canvas = ann.library.create("canvas", "Week 1", folder);
  await settle(ann);

  const sharedRow: SharedWithMeRow = {
    edited_at: null,
    kind: "folder",
    last_opened_at: null,
    node_id: folder,
    opened_at: null,
    owner_colour: 2,
    owner_id: ANN.id,
    owner_name: "Ann",
    role: "editor",
    set_aside: false,
    shared_at: new Date().toISOString(),
    source: "email",
    state: "ok",
    title: "Course",
  };
  let currentAccess: BoardAccessJson = {
    epoch: 3,
    liveEligible: true,
    owner: { colour: 2, displayName: "Ann", userId: ANN.id },
    realtime_tuning: null,
    role: "editor",
    shareRoot: folder,
    state: "ok",
    title: "Week 1",
    ...access,
  };
  // Blocking Ann (§13.2) ends the share on the server.
  let listed = true;
  const bobShare = fakeShare({
    access: () => currentAccess,
    blockUser: async () => {
      listed = false;
    },
    sharedWithMe: async () => (listed ? [sharedRow] : []),
  });
  const transport = new FakeTransport();
  const bobRemote = new FakeRemote(server, BOB.id);
  const bob = new Account(BOB, new MemoryDb(), bobRemote, "00000000000000bb", () => {}, { shareRemote: bobShare.share, transport });
  await bob.load();
  await bob.sharing.refresh();
  await bob.library.refresh();
  return {
    ann,
    bob,
    bobRemote,
    bobShare,
    canvas,
    folder,
    server,
    setAccess: (next: Partial<BoardAccessJson>) => (currentAccess = { ...currentAccess, ...next }),
    transport,
  };
}

/** Open a board on an account like the page does: the board, attached, plus the live link. */
async function openPage(account: Account, id: string) {
  const opened = account.openBoard(id);
  const page = { applied: 0, board: emptyBoard() as Board, close: () => {} };
  page.board = await opened.board;
  const handlers: ActiveBoardHandlers = {
    applyRemote: (apply) => {
      page.applied += 1;
      page.board = apply(page.board, true);
    },
    getBoard: () => page.board,
  };
  const detach = account.boards.attach(id, handlers);
  page.close = () => {
    detach();
    opened.release();
  };
  await account.boards.idle(id);
  await tick();
  return page;
}

describe("sharing: library split", () => {
  it("keeps another owner's rows out of the library and in Shared with me", async () => {
    const { bob, canvas, folder } = await sharedFolder();
    expect(bob.library.getItems()).toEqual([]);
    expect(bob.sharing.getEntries().map((entry) => entry.nodeId)).toEqual([folder]);
    expect(bob.sharing.childrenOf(folder).map((row) => row.id)).toEqual([canvas]);
    expect(bob.sharing.ownerOf(canvas)).toBe(ANN.id);
    expect(bob.sharing.canEdit(canvas)).toBe(true);
    expect(bob.sharing.trail(canvas).map((row) => row.id)).toEqual([folder, canvas]);
  });

  it("a board made inside the shared folder belongs to the folder's owner and stays out of the library", async () => {
    const { bob, folder, server } = await sharedFolder();
    const id = bob.sharing.create("canvas", "Bob's notes", folder)!;
    expect(bob.library.getItems()).toEqual([]);
    await settle(bob);
    expect(server.nodes.get(id)?.owner_id).toBe(ANN.id);
    await bob.library.refresh();
    expect(bob.library.get(id)).toBeNull();
    expect(bob.sharing.row(id)?.parent_id).toBe(folder);
  });

  it("with sharing off, nothing of it shows", async () => {
    const server = new FakeServer();
    const ann = new Account(ANN, new MemoryDb(), new FakeRemote(server, ANN.id), "00000000000000aa", () => {});
    await ann.load();
    await ann.sharing.refresh();
    expect(ann.sharing.enabled).toBe(false);
    expect(ann.sharing.getEntries()).toEqual([]);
  });
});

describe("sharing: the live board", () => {
  it("joins the board's topic and merges a patch broadcast without asking the server", async () => {
    const { ann, bob, bobRemote, canvas, transport } = await sharedFolder();
    const page = await openPage(bob, canvas);
    await tick();
    expect(transport.last.topic).toBe(`board:${canvas}:3`);

    const annPage = await openPage(ann, canvas);
    const line = stroke();
    annPage.board = { ...annPage.board, strokes: [line] };
    ann.boards.commitLocal(canvas, annPage.board);
    ann.boards.saveNow(false);
    await settle(ann);

    const fetches = bobRemote.calls.filter((call) => call === "boardChanges").length;
    // What Ann's device would broadcast: the stored patch, as base64.
    const serverBoard = (ann.remote as FakeRemote).server.boards.get(canvas)!;
    const patch = serverBoard.patches.at(-1)!;
    transport.last.handlers.onMessage("patch", { patch_b64: toBase64(patch.body), seq: patch.seq, v: 1 });
    await bob.boards.idle(canvas);
    await tick();
    expect(page.board.strokes.map((item) => item.id)).toEqual([line.id]);
    expect(bobRemote.calls.filter((call) => call === "boardChanges").length).toBe(fetches);
    page.close();
    annPage.close();
  });

  it("a patch past a gap catches up from the server after the wait", async () => {
    const { ann, bob, bobRemote, canvas, transport } = await sharedFolder();
    const page = await openPage(bob, canvas);
    await tick();
    const annPage = await openPage(ann, canvas);
    const lines = [stroke(0), stroke(20)];
    for (const line of lines) {
      annPage.board = { ...annPage.board, strokes: [...annPage.board.strokes, line] };
      ann.boards.commitLocal(canvas, annPage.board);
      ann.boards.saveNow(false);
      await settle(ann);
    }
    const head = (ann.remote as FakeRemote).server.boards.get(canvas)!.head;
    const fetches = bobRemote.calls.filter((call) => call === "boardChanges").length;
    transport.last.handlers.onMessage("patch", { seq: head, v: 1 });
    await tick(60);
    await bob.boards.idle(canvas);
    await tick();
    expect(bobRemote.calls.filter((call) => call === "boardChanges").length).toBeGreaterThan(fetches);
    expect(page.board.strokes.map((item) => item.id).sort()).toEqual(lines.map((line) => line.id).sort());
    page.close();
    annPage.close();
  });

  it("broadcasts this device's saved patch on the channel", async () => {
    const { bob, canvas, transport } = await sharedFolder();
    const page = await openPage(bob, canvas);
    await tick();
    page.board = { ...page.board, strokes: [stroke()] };
    bob.boards.commitLocal(canvas, page.board);
    bob.boards.saveNow(false);
    await settle(bob);
    const patches = transport.sent.filter((message) => message.event === "patch");
    expect(patches).toHaveLength(1);
    expect(patches[0].payload).toMatchObject({ v: 1 });
    expect(typeof (patches[0].payload as { patch_b64?: string }).patch_b64).toBe("string");
    page.close();
  });

  it("rotate asks board_access and moves to the new epoch; a kick asks again and a gone answer closes the board", async () => {
    const { bob, bobShare, canvas, setAccess, transport } = await sharedFolder();
    const page = await openPage(bob, canvas);
    await tick();
    const asked = () => bobShare.calls.filter((call) => call === "boardAccess").length;
    const before = asked();
    setAccess({ epoch: 4 });
    transport.last.handlers.onMessage("rotate", { epoch: 4, v: 1 });
    await tick();
    expect(asked()).toBe(before + 1);
    expect(transport.last.topic).toBe(`board:${canvas}:4`);

    setAccess({ role: null, state: "gone" });
    transport.last.handlers.onMessage("kick", { reason: "removed", userId: BOB.id, v: 1 });
    await tick();
    await tick();
    expect(asked()).toBe(before + 2);
    expect(bob.live.lost).toEqual({ id: canvas, reason: "removed" });
    expect(bob.sharing.row(canvas)).toBeNull();
    page.close();
    await tick();
    // Closing the page writes nothing back.
    expect(await bob.boards.stored(canvas)).toBeNull();
  });

  it("a kick for someone else changes nothing", async () => {
    const { bob, bobShare, canvas, transport } = await sharedFolder();
    const page = await openPage(bob, canvas);
    await tick();
    const before = bobShare.calls.length;
    transport.last.handlers.onMessage("kick", { reason: "removed", userId: ANN.id, v: 1 });
    await tick();
    expect(bobShare.calls.length).toBe(before);
    page.close();
  });

  it("a viewer's board is read-only and joins without sending", async () => {
    const { bob, canvas, transport } = await sharedFolder({ role: "viewer" });
    const page = await openPage(bob, canvas);
    await tick();
    expect(bob.sharedReadOnly(canvas)).toBe(true);
    expect(transport.joins).toHaveLength(1);
    expect(transport.sent).toEqual([]);
    page.close();
  });

  it("live_enabled false keeps the board on polling: board_access, no channel", async () => {
    const { bob, bobShare, canvas, transport } = await sharedFolder({ realtime_tuning: { live_enabled: false } });
    const page = await openPage(bob, canvas);
    await tick();
    expect(bobShare.calls).toContain("boardAccess");
    expect(transport.joins).toEqual([]);
    page.close();
  });

  it("live_strokes false keeps the channel (only the stroke stream is off)", async () => {
    const { bob, canvas, transport } = await sharedFolder({ realtime_tuning: { live_strokes: false } });
    const page = await openPage(bob, canvas);
    await tick();
    expect(transport.joins.length).toBe(1);
    expect(bob.sharing.tuning.live_strokes).toBe(false);
    page.close();
  });

  it("an own board nobody shares makes no sharing call and opens no channel", async () => {
    const server = new FakeServer();
    const share = fakeShare({});
    const transport = new FakeTransport();
    const ann = new Account(ANN, new MemoryDb(), new FakeRemote(server, ANN.id), "00000000000000aa", () => {}, { shareRemote: share.share, transport });
    await ann.load();
    await ann.sharing.refresh();
    const id = ann.library.create("canvas", "Mine", null);
    await settle(ann);
    const page = await openPage(ann, id);
    await tick();
    expect(share.calls).not.toContain("boardAccess");
    expect(transport.joins).toEqual([]);
    page.close();
  });
});

describe("sharing: set-aside changes (§8.2)", () => {
  it("sends again the saves and the library changes refused as paused, once the share is active", () => {
    const failed = [
      { code: "PT403", failed: "sharing_paused", op: { boardId: "b1", body: new Uint8Array(), patchId: "p", t: "patch" }, tries: 1 },
      { code: "PT403", failed: "board_view_only", op: { boardId: "b2", body: new Uint8Array(), patchId: "q", t: "patch" }, tries: 1 },
      { code: "PT403", failed: "sharing_paused", op: { id: "n1", patch: { name: "x" }, t: "node-update" }, tries: 1 },
      { code: "PT403", failed: "sharing_paused", op: { row: { id: "new", parent_id: "f1" }, t: "node-insert" }, tries: 1 },
      { code: "PT403", failed: "owner_only", op: { id: "n2", patch: { name: "y" }, t: "node-update" }, tries: 1 },
      { code: "PT402", failed: "plan", op: { boardId: "b1", body: new Uint8Array(), patchId: "r", t: "patch" }, tries: 1 },
    ];
    let retried: unknown[] = [];
    const outbox = {
      failedEntries: () => failed,
      retryFailed: async (match: (entry: unknown) => boolean) => {
        retried = failed.filter(match);
      },
    };
    const sharing = new SharingStore({ outbox } as never);
    sharing.retrySetAside((node) => ["b1", "b2", "n1", "f1", "n2"].includes(node));
    expect(retried.map((entry) => (entry as { op: { t: string } }).op.t)).toEqual(["patch", "patch", "node-update", "node-insert"]);
  });
});

describe("sharing: duplicate to my boards", () => {
  it("copies a shared folder with its boards into the member's own library, with fresh ids", async () => {
    const { ann, bob, canvas, folder } = await sharedFolder();
    const annPage = await openPage(ann, canvas);
    const line = stroke();
    annPage.board = { ...annPage.board, strokes: [line] };
    ann.boards.commitLocal(canvas, annPage.board);
    ann.boards.saveNow(false);
    await settle(ann);
    annPage.close();

    const { duplicateToMine } = await import("./duplicate");
    const result = await duplicateToMine(bob, folder, (title) => `${title} (copy)`);
    expect(result.outcome).toBe("copied");
    await settle(bob);
    const items = bob.library.getItems();
    expect(items.map((item) => item.kind).sort()).toEqual(["canvas", "folder"]);
    expect(items.some((item) => item.id === folder || item.id === canvas)).toBe(false);
    const copy = items.find((item) => item.kind === "canvas")!;
    const board = await bob.boards.stored(copy.id);
    expect(board?.strokes).toHaveLength(1);
    expect(board?.strokes[0].id).not.toBe(line.id);
  });
});

describe("sharing: blocking (§13.2)", () => {
  it("blocking the owner closes their open board and drops their shares from the device", async () => {
    const { bob, bobShare, canvas, folder, setAccess } = await sharedFolder();
    const page = await openPage(bob, canvas);
    setAccess({ epoch: null, liveEligible: false, owner: null, role: null, shareRoot: null, state: "gone", title: null });
    await bob.sharing.block(ANN.id, () => bob.live.refresh());
    expect(bobShare.calls).toContain("blockUser");
    expect(bob.live.lost?.id).toBe(canvas);
    expect(bob.sharing.getEntries().map((entry) => entry.nodeId)).not.toContain(folder);
    expect(bob.sharing.row(canvas)).toBeNull();
    page.close();
  });

  it("Settings' list: blocked_users, then Unblock removes the row", async () => {
    const rows = [{ blocked_at: new Date().toISOString(), colour: 2, display_name: "Ann", user_id: ANN.id }];
    const { calls, share } = fakeShare({ blockedUsers: async () => rows, unblockUser: async () => {} });
    const bob = new Account(BOB, new MemoryDb(), new FakeRemote(new FakeServer(), BOB.id), "00000000000000bb", () => {}, { shareRemote: share });
    expect(bob.sharing.blocked).toBeNull();
    await bob.sharing.loadBlocked();
    expect(bob.sharing.isBlocked(ANN.id)).toBe(true);
    await bob.sharing.unblock(ANN.id);
    expect(calls).toContain("unblockUser");
    expect(bob.sharing.blocked).toEqual([]);
    expect(bob.sharing.isBlocked(ANN.id)).toBe(false);
  });

  it("a report is sent as given; the server's refusal reaches the caller", async () => {
    const sent: unknown[] = [];
    const { share } = fakeShare({
      reportAbuse: async (report) => {
        sent.push(report);
        if (sent.length > 1) throw new Error("report_rate_limited");
      },
    });
    const bob = new Account(BOB, new MemoryDb(), new FakeRemote(new FakeServer(), BOB.id), "00000000000000bb", () => {}, { shareRemote: share });
    const report = { board_id: "b", details: null, item_id: null, reason: "spam" as const, reported_user_id: null };
    await bob.sharing.report(report);
    expect(sent).toEqual([report]);
    await expect(bob.sharing.report(report)).rejects.toThrow("report_rate_limited");
  });
});
