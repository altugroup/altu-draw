// SPDX-License-Identifier: AGPL-3.0-or-later

import { readFileSync } from "node:fs";
import { inflateRawSync } from "node:zlib";
import { describe, expect, it, vi } from "vitest";
import { fixturePath } from "../../../test/fixtures";
import { FakeRemote, FakeServer } from "../../../test/store/fakeRemote";
import { BACKGROUND_ID, DEFAULT_BACKGROUND } from "../board/background";
import { emptyBoard, type Board, type BoardImage, type Stroke } from "../board/types";
import { boardOfRecords, crc32, decodePatch, decodeSnapshot, encodePatch, encodeSnapshot, idFromLegacy, toHex } from "../codec";
import { exportAccount } from "../export/exportAccount";
import { PathNames, safeName } from "../export/zip";
import { acquireDeviceId } from "./device";
import { inflateMessage } from "../codec/compress";
import { decodeMessage } from "../codec/message";
import type { Sticker } from "../stickers";
import { Account } from "./account";
import { BoardUnavailable, COMPACT_PATCHES, type ActiveBoardHandlers, type BoardRow } from "./boards";
import { fromBase64, fromBytea, sha256Hex, toBase64, toBytea, uuidFromName } from "./bytes";
import type { LegacyData } from "./legacy";
import { TRASH_DAYS } from "./library";
import { MemoryDb } from "./local";
import { Outbox, type OutboxOp } from "./outbox";
import { RemoteError, type NodeRow } from "./remote";

// ── Helpers ─────────────────────────────────────────────────────────────

const USER = { email: "ann@example.test", id: "11111111-1111-4111-8111-111111111111" };
const DEVICE_A = "00000000000000aa";
const DEVICE_B = "00000000000000bb";

let nextId = 0;
const itemId = () => (++nextId).toString(16).padStart(16, "0");

const stroke = (id = itemId(), x = 0): Stroke => ({
  brush: "pen",
  color: "#ffffff",
  geometry: { from: { x, y: 0 }, kind: "line", to: { x: x + 10, y: 10 } },
  id,
  opacity: 1,
  precision: 3,
  width: 2,
});

const withStrokes = (board: Board, ...strokes: Stroke[]): Board => ({ ...board, strokes: [...board.strokes, ...strokes] });
const without = (board: Board, id: string): Board => ({ ...board, strokes: board.strokes.filter((item) => item.id !== id) });
const moved = (board: Board, id: string, x: number): Board => ({
  ...board,
  strokes: board.strokes.map((item) => (item.id === id ? { ...stroke(id, x) } : item)),
});
const ids = (board: Board) => board.strokes.map((item) => item.id);

class Device {
  readonly remote: FakeRemote;
  account: Account;
  changes = 0;

  constructor(
    readonly server: FakeServer,
    readonly deviceId: string,
    readonly db = new MemoryDb()
  ) {
    this.remote = new FakeRemote(server, USER.id);
    this.account = this.make();
  }

  private make() {
    return new Account(USER, this.db, this.remote, this.deviceId, () => {
      this.changes += 1;
    });
  }

  load() {
    return this.account.load();
  }

  /** The page was closed and opened again: a new store on the same database. */
  async restart() {
    this.account.dispose();
    this.account = this.make();
    await this.account.load();
  }

  /** Everything queued has been sent (or the queue is blocked). */
  async settle() {
    await this.account.outbox.flush();
    for (const id of this.account.library.getItems().map((item) => item.id)) await this.account.boards.idle(id);
    await new Promise((resolve) => setTimeout(resolve, 0));
    await this.account.outbox.flush();
    for (const id of this.account.library.getItems().map((item) => item.id)) await this.account.boards.idle(id);
  }
}

/** An open canvas as the page holds it: the live board plus the store hookup. */
class Page {
  board: Board = emptyBoard();
  applied = 0;
  private release = () => {};
  private detach = () => {};

  constructor(
    readonly device: Device,
    readonly id: string
  ) {}

  async open() {
    const opened = this.device.account.boards.open(this.id);
    this.release = opened.release;
    this.board = await opened.board;
    const handlers: ActiveBoardHandlers = {
      applyRemote: (apply) => {
        this.applied += 1;
        this.board = apply(this.board, true);
      },
      getBoard: () => this.board,
    };
    this.detach = this.device.account.boards.attach(this.id, handlers);
    await this.device.account.boards.idle(this.id);
    await new Promise((resolve) => setTimeout(resolve, 0));
    await this.device.account.boards.idle(this.id);
    return this;
  }

  /** A local edit: the board changes and the store is told. */
  edit(change: (board: Board) => Board) {
    this.board = change(this.board);
    this.device.account.boards.commitLocal(this.id, this.board);
  }

  /** Save now (as when the tab is hidden) and wait until it is sent. */
  async save() {
    this.device.account.boards.saveNow(false);
    await this.device.settle();
  }

  async check() {
    await this.device.account.boards.check(this.id);
    await this.device.settle();
  }

  close() {
    this.detach();
    this.release();
  }
}

async function twoDevices() {
  const server = new FakeServer();
  const a = new Device(server, DEVICE_A);
  const b = new Device(server, DEVICE_B);
  await a.load();
  await b.load();
  const id = a.account.library.create("canvas", "Shared", null);
  await a.settle();
  await b.account.library.refresh();
  return { a, b, id, server };
}

const serverRecords = async (server: FakeServer, id: string) => {
  const board = server.boards.get(id)!;
  const sets = [];
  if (board.snapshot) sets.push(decodeMessage(await inflateMessage(board.snapshot)));
  for (const patch of board.patches) sets.push(decodeMessage(await inflateMessage(patch.body)));
  return sets;
};

const quiet = () => vi.spyOn(console, "error").mockImplementation(() => {});

// ── Bytes ───────────────────────────────────────────────────────────────

describe("bytes", () => {
  it("base64 and bytea text round-trip every byte value", () => {
    const all = Uint8Array.from({ length: 1000 }, (_, i) => (i * 7) & 0xff);
    for (const length of [0, 1, 2, 3, 4, 255, 1000]) {
      const bytes = all.slice(0, length);
      expect(fromBase64(toBase64(bytes))).toEqual(bytes);
      expect(toBase64(bytes)).toBe(Buffer.from(bytes).toString("base64"));
      expect(fromBytea(toBytea(bytes))).toEqual(bytes);
    }
    expect(toBytea(new Uint8Array([0, 255, 16]))).toBe("\\x00ff10");
  });

  it("sha256Hex matches the standard vectors", async () => {
    expect(await sha256Hex(new Uint8Array())).toBe("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    expect(await sha256Hex(new TextEncoder().encode("abc"))).toBe("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  });

  it("uuidFromName is a stable, well-formed uuid", () => {
    const one = uuidFromName("user:legacy-node:abc");
    expect(one).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(uuidFromName("user:legacy-node:abc")).toBe(one);
    expect(uuidFromName("user:legacy-node:abd")).not.toBe(one);
  });
});

// ── Outbox ──────────────────────────────────────────────────────────────

const nodeOp = (id: string): OutboxOp => ({ id, patch: { name: id }, t: "node-update" });
const patchOp = (boardId: string, ...strokes: Stroke[]): OutboxOp => ({
  boardId,
  body: encodePatch({
    records: strokes.map((d, i) => ({ c: i + 1, d, id: d.id, k: "stroke" as const, oc: i + 1, op: DEVICE_A, p: DEVICE_A })),
    tombstones: [],
  }),
  patchId: `patch-${itemId()}`,
  t: "patch",
});

describe("outbox", () => {
  it("sends in the order queued and forgets what was sent", async () => {
    const db = new MemoryDb();
    const sent: string[] = [];
    const outbox = new Outbox(db, async (op) => void sent.push(op.t === "node-update" ? op.id : op.t));
    await db.write(outbox.queue([nodeOp("a"), nodeOp("b")]));
    await db.write(outbox.queue([nodeOp("c")]));
    expect(outbox.state).toEqual({ failed: 0, pending: 3 });
    await outbox.flush();
    expect(sent).toEqual(["a", "b", "c"]);
    expect(outbox.state).toEqual({ failed: 0, pending: 0 });
    expect(await db.keys("outbox")).toEqual([]);
  });

  it("keeps everything while offline, across a restart, and sends it in order afterwards", async () => {
    const db = new MemoryDb();
    let online = false;
    const sent: string[] = [];
    const send = async (op: OutboxOp) => {
      if (!online) throw new RemoteError("offline", "Failed to fetch");
      sent.push(op.t === "node-update" ? op.id : op.t);
    };
    const first = new Outbox(db, send);
    await db.write(first.queue([nodeOp("a"), nodeOp("b")]));
    await first.flush();
    expect(first.blocked).toBe("offline");
    expect(first.state.pending).toBe(2);
    first.stop();

    const second = new Outbox(db, send);
    await second.load();
    expect(second.state.pending).toBe(2);
    await db.write(second.queue([nodeOp("c")]));
    online = true;
    await second.flush();
    expect(sent).toEqual(["a", "b", "c"]);
    expect(second.blocked).toBeNull();
    second.stop();
  });

  it("sets a refused change aside and carries on", async () => {
    const errors = quiet();
    const db = new MemoryDb();
    const sent: string[] = [];
    const outbox = new Outbox(db, async (op) => {
      if (op.t === "node-update" && op.id === "bad") throw new RemoteError("rejected", "violates check constraint");
      sent.push(op.t === "node-update" ? op.id : op.t);
    });
    await db.write(outbox.queue([nodeOp("a"), nodeOp("bad"), nodeOp("c")]));
    await outbox.flush();
    expect(sent).toEqual(["a", "c"]);
    expect(outbox.state).toEqual({ failed: 1, pending: 0 });
    expect((await db.all<{ failed?: string }>("outbox")).map((entry) => entry.value.failed)).toEqual(["violates check constraint"]);
    errors.mockRestore();
  });

  it("a session problem blocks the queue as 'auth' and keeps the change", async () => {
    const db = new MemoryDb();
    const outbox = new Outbox(db, async () => {
      throw new RemoteError("auth", "JWT expired");
    });
    await db.write(outbox.queue([nodeOp("a")]));
    await outbox.flush();
    expect(outbox.blocked).toBe("auth");
    expect(outbox.state.pending).toBe(1);
    outbox.stop();
  });

  it("folds untried patches of one board into one, with a new patch id", async () => {
    const db = new MemoryDb();
    const bodies: { boardId: string; ids: string[]; patchId: string }[] = [];
    const outbox = new Outbox(db, async (op) => {
      if (op.t === "patch") bodies.push({ boardId: op.boardId, ids: decodePatch(op.body).records.map((r) => r.id), patchId: op.patchId });
    });
    const [s1, s2, s3, s4] = [stroke(), stroke(), stroke(), stroke()];
    const first = patchOp("board-1", s1);
    await db.write(outbox.queue([first]));
    await db.write(outbox.queue([patchOp("board-1", s2)]));
    await db.write(outbox.queue([patchOp("board-2", s3)]));
    await db.write(outbox.queue([patchOp("board-1", s4)]));
    expect(outbox.state.pending).toBe(3);
    expect(await db.keys("outbox")).toHaveLength(3);
    await outbox.flush();
    expect(bodies.map((body) => [body.boardId, body.ids])).toEqual([
      ["board-1", [s1.id, s2.id]],
      ["board-2", [s3.id]],
      ["board-1", [s4.id]],
    ]);
    expect(bodies[0].patchId).not.toBe((first as { patchId: string }).patchId);
  });

  it("does not fold into a patch that has been tried (the server may have it)", async () => {
    const db = new MemoryDb();
    let online = false;
    const seen: string[] = [];
    const outbox = new Outbox(db, async (op) => {
      if (op.t === "patch") seen.push(op.patchId);
      if (!online) throw new RemoteError("offline", "Failed to fetch");
    });
    const first = patchOp("board-1", stroke()) as Extract<OutboxOp, { t: "patch" }>;
    await db.write(outbox.queue([first]));
    await outbox.flush();
    await db.write(outbox.queue([patchOp("board-1", stroke())]));
    expect(outbox.state.pending).toBe(2);
    online = true;
    await outbox.flush();
    expect(seen[0]).toBe(first.patchId);
    expect(seen.filter((id) => id === first.patchId)).toHaveLength(2);
    expect(seen).toHaveLength(3);
    outbox.stop();
  });

  it("skips an entry another tab has already sent", async () => {
    const db = new MemoryDb();
    const writer = new Outbox(db, async () => {});
    await db.write(writer.queue([nodeOp("a"), nodeOp("b")]));
    const sent: string[] = [];
    const other = new Outbox(db, async (op) => void sent.push(op.t === "node-update" ? op.id : op.t));
    await other.load();
    await writer.flush(); // the first tab sends both and removes them
    await other.flush();
    expect(sent).toEqual([]);
    expect(other.state.pending).toBe(0);
  });
});

// ── Boards ──────────────────────────────────────────────────────────────

describe("boards: saving and catching up", () => {
  it("a board drawn on one device opens on another", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const [s1, s2] = [stroke(), stroke()];
    pageA.edit((board) => withStrokes(board, s1));
    pageA.edit((board) => withStrokes(board, s2));
    await pageA.save();
    expect(server.boards.get(id)!.patches).toHaveLength(1); // one patch per save
    expect(a.account.outbox.state.pending).toBe(0);

    const pageB = await new Page(b, id).open();
    expect(ids(pageB.board)).toEqual([s1.id, s2.id]);
    expect(pageB.board.strokes[0]).toEqual(s1);
  });

  it("changes go both ways on a change check, and the device's own patch coming back changes nothing", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const pageB = await new Page(b, id).open();
    const s1 = stroke();
    pageA.edit((board) => withStrokes(board, s1));
    await pageA.save();
    await pageB.check();
    expect(ids(pageB.board)).toEqual([s1.id]);

    const s2 = stroke();
    pageB.edit((board) => withStrokes(board, s2));
    await pageB.save();
    const liveStroke = pageA.board.strokes[0];
    const appliedBefore = pageA.applied;
    await pageA.check();
    expect(ids(pageA.board)).toEqual([s1.id, s2.id]);
    expect(pageA.applied).toBe(appliedBefore + 1);
    // A's own stroke is still the very object the engine holds.
    expect(pageA.board.strokes[0]).toBe(liveStroke);

    const appliedB = pageB.applied;
    await pageB.check();
    await pageB.check();
    expect(pageB.applied).toBe(appliedB); // nothing new: nothing touched
  });

  it("a check during unsaved edits merges without losing them", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const pageB = await new Page(b, id).open();
    const [mine, theirs] = [stroke(), stroke()];
    pageB.edit((board) => withStrokes(board, theirs));
    await pageB.save();
    pageA.edit((board) => withStrokes(board, mine)); // not saved yet
    await pageA.check();
    expect(new Set(ids(pageA.board))).toEqual(new Set([mine.id, theirs.id]));
    await pageA.save();
    await pageB.check();
    expect(ids(pageB.board)).toEqual(ids(pageA.board));
  });

  it("edits made offline are kept on the device and reach the other device after reconnecting", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const pageB = await new Page(b, id).open();
    a.remote.offline = true;
    const drawn = [stroke(), stroke(), stroke()];
    for (const item of drawn) {
      pageA.edit((board) => withStrokes(board, item));
      await pageA.save();
    }
    expect(a.account.outbox.blocked).toBe("offline");
    expect(server.boards.get(id)!.patches).toHaveLength(0);
    await pageB.check();
    expect(ids(pageB.board)).toEqual([]);

    // The page is closed and reopened while still offline: nothing is lost.
    pageA.close();
    await a.restart();
    const reopened = await new Page(a, id).open();
    expect(ids(reopened.board)).toEqual(drawn.map((item) => item.id));
    expect(a.account.outbox.state.pending).toBeGreaterThan(0);

    a.remote.offline = false;
    await a.account.sync("front");
    await a.settle();
    expect(a.account.outbox.state.pending).toBe(0);
    await pageB.check();
    expect(ids(pageB.board)).toEqual(drawn.map((item) => item.id));
    a.account.dispose();
  });

  it("changes not yet in the outbox when the page dies are sent after a restart", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const s1 = stroke();
    pageA.edit((board) => withStrokes(board, s1));
    // Only the 0.4 s local save has happened: the row is written with the id marked dirty.
    await new Promise((resolve) => setTimeout(resolve, 450));
    await a.account.boards.idle(id);
    expect((await a.db.get<BoardRow>("boards", id))!.dirty).toEqual([s1.id]);
    expect(a.account.outbox.state.pending).toBe(0);
    await a.restart(); // the tab is killed before the 1.5 s upload
    const reopened = await new Page(a, id).open();
    expect(ids(reopened.board)).toEqual([s1.id]);
    reopened.close(); // leaving the board saves
    await a.settle();
    const pageB = await new Page(b, id).open();
    expect(ids(pageB.board)).toEqual([s1.id]);
  });

  it("concurrent edits to different items both survive", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const [s1, s2] = [stroke(), stroke()];
    pageA.edit((board) => withStrokes(board, s1, s2));
    await pageA.save();
    const pageB = await new Page(b, id).open();

    const fromB = stroke();
    pageA.edit((board) => moved(board, s1.id, 500));
    pageB.edit((board) => withStrokes(moved(board, s2.id, 900), fromB));
    await pageA.save();
    await pageB.save();
    await pageA.check();
    await pageB.check();
    expect(pageA.board.strokes).toEqual(pageB.board.strokes);
    expect(ids(pageA.board)).toEqual([s1.id, s2.id, fromB.id]);
    expect(pageA.board.strokes[0].geometry).toEqual(stroke(s1.id, 500).geometry);
    expect(pageA.board.strokes[1].geometry).toEqual(stroke(s2.id, 900).geometry);
  });

  it("delete against edit: the later write wins on both devices", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const [kept, lost] = [stroke(), stroke()];
    pageA.edit((board) => withStrokes(board, kept, lost));
    await pageA.save();
    const pageB = await new Page(b, id).open();

    // `kept`: A deletes it (one write), B edits it twice (the later clock).
    pageA.edit((board) => without(board, kept.id));
    pageB.edit((board) => moved(board, kept.id, 100));
    pageB.edit((board) => moved(board, kept.id, 200));
    // `lost`: A edits it once, B edits then deletes it (the later clock).
    pageA.edit((board) => moved(board, lost.id, 300));
    pageB.edit((board) => without(board, lost.id));
    await pageA.save();
    await pageB.save();
    await pageA.check();
    await pageB.check();
    await pageA.check();
    expect(ids(pageA.board)).toEqual([kept.id]);
    expect(pageA.board.strokes).toEqual(pageB.board.strokes);
    expect(pageA.board.strokes[0].geometry).toEqual(stroke(kept.id, 200).geometry);
    // And it stays that way after a reload from the device's copy.
    await a.restart();
    expect(ids((await a.account.boards.stored(id))!)).toEqual([kept.id]);
  });

  it("a save whose reply is lost is stored once (patch_id)", async () => {
    const { a, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    a.remote.loseNextReply = true;
    pageA.edit((board) => withStrokes(board, stroke()));
    await pageA.save(); // the first try "fails"; the retry gets the same seq back
    expect(a.remote.calls.filter((call) => call === "appendPatch")).toHaveLength(2);
    expect(a.account.outbox.state.pending).toBe(0);
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    expect((await a.db.get<BoardRow>("boards", id))!.seq).toBe(1);
    a.account.dispose();
  });

  it("leaving the page hands the patch to the browser at once; the outbox copy is the same patch", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const s1 = stroke();
    pageA.edit((board) => withStrokes(board, s1));
    a.account.boards.saveNow(); // pagehide / hidden
    expect(a.remote.keepalives).toHaveLength(1);
    expect(decodePatch(a.remote.keepalives[0].body).records.map((r) => r.id)).toEqual([s1.id]);
    expect(server.boards.get(id)!.patches).toHaveLength(1); // already there, before any await
    await a.account.boards.idle(id);
    expect(a.account.outbox.state.pending).toBe(1); // kept in case the request never left
    await a.account.outbox.flush();
    await a.settle();
    expect(server.boards.get(id)!.patches).toHaveLength(1); // same patch_id: stored once
    const pageB = await new Page(b, id).open();
    expect(ids(pageB.board)).toEqual([s1.id]);
  });

  it("a keep-alive request that never left is made up for by the outbox", async () => {
    const { a, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    a.remote.deliverKeepalive = false;
    pageA.edit((board) => withStrokes(board, stroke()));
    a.account.boards.saveNow();
    await a.account.boards.idle(id);
    expect(server.boards.get(id)!.patches).toHaveLength(0);
    await a.restart();
    await a.account.sync("start");
    await a.settle();
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    a.account.dispose();
  });

  it("a board this device has never held cannot be opened offline, and says why", async () => {
    const { a, b, id } = await twoDevices();
    const pageA = await new Page(a, id).open();
    pageA.edit((board) => withStrokes(board, stroke()));
    await pageA.save();
    b.remote.offline = true;
    const opened = b.account.boards.open(id);
    await expect(opened.board).rejects.toMatchObject({ reason: "offline" });
    await expect(opened.board).rejects.toBeInstanceOf(BoardUnavailable);
    opened.release();
    // Once it has been opened online, it opens offline too.
    b.remote.offline = false;
    const online = await new Page(b, id).open();
    online.close();
    b.remote.offline = true;
    const offline = await new Page(b, id).open();
    expect(offline.board.strokes).toHaveLength(1);
  });

  it("a board saved by a newer format version is refused with 'update', not shown empty", async () => {
    const { a, b, id, server } = await twoDevices();
    const newer = encodePatch({ records: [], tombstones: [] });
    newer[3] = 99; // the version byte (spec/board-format.md §2)
    server.boards.get(id)!.patches.push({ body: newer, patchId: "from-the-future", seq: 1 });
    server.boards.get(id)!.head = 1;
    const opened = b.account.boards.open(id);
    await expect(opened.board).rejects.toMatchObject({ reason: "update" });
    // A device that holds the board keeps its copy and does not move past the patch.
    const pageA = await new Page(a, id).open();
    await expect(a.account.boards.check(id)).rejects.toMatchObject({ reason: "update" });
    expect((await a.db.get<BoardRow>("boards", id))!.seq).toBe(0);
    expect(await a.account.boards.compact(id).catch((error) => error.reason)).toBe("update");
    expect(server.boards.get(id)!.snapshot).toBeNull();
    pageA.close();
  });

  it("a damaged patch is skipped instead of locking the board", async () => {
    const errors = quiet();
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const [s1, s2] = [stroke(), stroke()];
    pageA.edit((board) => withStrokes(board, s1));
    await pageA.save();
    const board = server.boards.get(id)!;
    board.head = 2;
    board.patches.push({ body: Uint8Array.from([1, 2, 3, 4, 5, 6, 7, 8, 9]), patchId: "damaged", seq: 2 });
    pageA.edit((current) => withStrokes(current, s2));
    await pageA.save();
    const pageB = await new Page(b, id).open();
    expect(ids(pageB.board)).toEqual([s1.id, s2.id]);
    expect((await b.db.get<BoardRow>("boards", id))!.seq).toBe(3);
    errors.mockRestore();
  });

  it("a canvas deleted on another device stops saving here", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageB = await new Page(b, id).open();
    a.account.library.remove(id);
    await a.settle();
    await b.account.library.refresh();
    expect(b.account.library.isDeleted(id)).toBe(true);
    pageB.edit((board) => withStrokes(board, stroke()));
    await pageB.save();
    expect(server.boards.get(id)!.patches).toHaveLength(0);
    expect(await b.db.get("boards", id)).toBeUndefined();
  });
});

describe("boards: compaction", () => {
  async function fill(page: Page, count: number) {
    const drawn: Stroke[] = [];
    for (let i = 0; i < count; i += 1) {
      const item = stroke();
      drawn.push(item);
      page.edit((board) => withStrokes(board, item));
      await page.save();
    }
    return drawn;
  }

  it("past 100 patches the board is written back as one snapshot, and everyone stays in step", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const pageB = await new Page(b, id).open();
    const first = await fill(pageA, 40);
    await pageB.check();
    expect(ids(pageB.board)).toHaveLength(40);
    const rest = await fill(pageA, COMPACT_PATCHES - 40);
    await a.settle();
    const board = server.boards.get(id)!;
    await vi.waitFor(() => expect(board.snapshotSeq).toBe(COMPACT_PATCHES));
    await a.settle();
    expect(board.snapshotSeq).toBe(COMPACT_PATCHES);
    expect(board.patches).toHaveLength(0);
    expect(a.remote.calls.filter((call) => call === "compactBoard")).toHaveLength(1);

    // B was at seq 40: it gets the snapshot and ends with the same board.
    await pageB.check();
    expect(ids(pageB.board)).toEqual([...first, ...rest].map((item) => item.id));
    expect(pageB.board.strokes).toEqual(pageA.board.strokes);
    // A device that has never seen the board reads it from the snapshot alone.
    const c = new Device(server, "00000000000000cc");
    await c.load();
    await c.account.library.refresh();
    expect(ids((await new Page(c, id).open()).board)).toHaveLength(COMPACT_PATCHES);

    // Life goes on after it: seq keeps counting from the snapshot.
    const after = stroke();
    pageB.edit((board) => withStrokes(board, after));
    await pageB.save();
    expect(server.boards.get(id)!.patches.map((patch) => patch.seq)).toEqual([COMPACT_PATCHES + 1]);
    await pageA.check();
    expect(ids(pageA.board).at(-1)).toBe(after.id);
  });

  it("the snapshot holds only what the server had: an unsent change stays in the outbox and arrives later", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    await fill(pageA, 5);
    const unsent = stroke();
    pageA.edit((board) => withStrokes(board, unsent)); // committed locally, not saved
    expect(await a.account.boards.compact(id)).toBe(true);
    const [snapshot] = await serverRecords(server, id);
    expect(snapshot.kind).toBe("snapshot");
    expect("records" in snapshot && snapshot.records.map((record) => record.id)).not.toContain(unsent.id);
    expect(ids(pageA.board)).toContain(unsent.id); // still on screen
    await pageA.save();
    const pageB = await new Page(b, id).open();
    expect(ids(pageB.board)).toContain(unsent.id);
    expect(ids(pageB.board)).toHaveLength(6);
  });

  it("two devices compacting at once: one writes, the other is told false, nothing is lost", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const drawn = await fill(pageA, 6);
    const pageB = await new Page(b, id).open();
    // B reads the board for its compaction, then A compacts and saves one
    // more stroke before B's compact_board call goes out.
    const late = stroke();
    let interleaved = false;
    b.remote.before = async (call) => {
      if (call !== "compactBoard" || interleaved) return;
      interleaved = true;
      expect(await a.account.boards.compact(id)).toBe(true);
      pageA.edit((board) => withStrokes(board, late));
      await pageA.save();
    };
    expect(await b.account.boards.compact(id)).toBe(false);
    expect(server.boards.get(id)!.snapshotSeq).toBe(6);
    expect(server.boards.get(id)!.patches.map((patch) => patch.seq)).toEqual([7]);
    await pageB.check();
    await pageA.check();
    expect(ids(pageB.board)).toEqual([...drawn, late].map((item) => item.id));
    expect(pageB.board.strokes).toEqual(pageA.board.strokes);
  });

  it("a compaction that fails half-way leaves the board as it was", async () => {
    const { a, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    await fill(pageA, 3);
    a.remote.before = (call) => {
      if (call === "compactBoard") throw new RemoteError("offline", "Failed to fetch");
    };
    await expect(a.account.boards.compact(id)).rejects.toBeInstanceOf(RemoteError);
    expect(server.boards.get(id)!.snapshot).toBeNull();
    expect(server.boards.get(id)!.patches).toHaveLength(3);
    expect(ids(pageA.board)).toHaveLength(3);
  });
});

// ── Image files ─────────────────────────────────────────────────────────

const PNG = Uint8Array.from(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64"));
const OTHER = Uint8Array.from([...PNG, 0]);

async function addImage(page: Page, bytes = PNG): Promise<BoardImage> {
  const file = await page.device.account.files.put(new Blob([bytes.slice().buffer]), "png", 1, 1);
  const image: BoardImage = { file, height: 100, id: itemId(), layer: "behind", order: 0, width: 100, x: 0, y: 0 };
  page.edit((board) => ({ ...board, images: [...board.images, image] }));
  return image;
}

describe("image files", () => {
  it("a file is named by its hash, uploaded once, and shown on the other device", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const image = await addImage(pageA);
    expect(image.file.hash).toBe(await sha256Hex(PNG));
    await addImage(pageA); // the same picture a second time
    await pageA.save();
    const path = `${USER.id}/${image.file.hash}.png`;
    expect([...server.files.keys()]).toEqual([path]);
    expect(server.uploads).toEqual([path]);
    expect(server.boardFiles.get(id)!.map((row) => row.hash)).toEqual([image.file.hash]);

    const pageB = await new Page(b, id).open();
    expect(pageB.board.images.map((item) => item.file)).toEqual([image.file, image.file]);
    const url = await b.account.files.url(image.file);
    expect(url).toMatch(/^blob:/);
    // Downloaded once, then served from the device for good.
    b.remote.offline = true;
    await b.restart();
    expect(await b.account.files.url(image.file)).toMatch(/^blob:/);
    expect(b.remote.calls.filter((call) => call === "downloadFile")).toHaveLength(1);
  });

  it("the same picture on two canvases is stored once", async () => {
    const { a, id, server } = await twoDevices();
    const second = a.account.library.create("canvas", "Second", null);
    const pageA = await new Page(a, id).open();
    await addImage(pageA);
    await pageA.save();
    pageA.close();
    const pageA2 = await new Page(a, second).open();
    await addImage(pageA2);
    await pageA2.save();
    expect(server.files.size).toBe(1);
    expect(server.uploads).toHaveLength(1);
    expect(server.boardFiles.get(second)).toHaveLength(1);
  });

  it("an image added offline is uploaded before its patch when the device reconnects", async () => {
    const { a, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    a.remote.offline = true;
    await addImage(pageA);
    await pageA.save();
    expect(server.files.size).toBe(0);
    a.remote.offline = false;
    a.remote.calls.length = 0;
    await a.account.outbox.flush();
    await a.settle();
    expect(server.files.size).toBe(1);
    const order = a.remote.calls.filter((call) => ["uploadFile", "recordBoardFile", "appendPatch"].includes(call));
    expect(order).toEqual(["uploadFile", "recordBoardFile", "appendPatch"]);
    a.account.dispose();
  });

  it("compaction deletes the files nothing shows any more — after the grace hour, and never one used elsewhere", async () => {
    const { a, id, server } = await twoDevices();
    const other = a.account.library.create("canvas", "Other", null);
    const trashed = a.account.library.create("canvas", "Trashed", null);
    const pageA = await new Page(a, id).open();
    const gone = await addImage(pageA, PNG);
    const shared = await addImage(pageA, OTHER);
    const inTrash = await addImage(pageA, Uint8Array.from([...PNG, 1]));
    const inSticker = await addImage(pageA, Uint8Array.from([...PNG, 2]));
    const kept = await addImage(pageA, Uint8Array.from([...PNG, 3]));
    await pageA.save();
    pageA.close();
    for (const [board, image] of [[other, shared], [trashed, inTrash]] as const) {
      const page = await new Page(a, board).open();
      page.edit((current) => ({ ...current, images: [{ ...image, id: itemId() }] }));
      await page.save();
      page.close();
    }
    a.account.library.remove(trashed); // in the trash, not purged
    const sticker: Sticker = { createdAt: 1, height: 10, id: uuidFromName("sticker"), images: [{ ...inSticker, id: itemId() }], number: 0, strokes: [], texts: [], width: 10 };
    await a.account.stickers.add(sticker);
    await a.settle();
    expect(server.files.size).toBe(5);

    const page = await new Page(a, id).open();
    page.edit((board) => ({ ...board, images: board.images.filter((image) => image.id === kept.id) }));
    await page.save();

    // Within the hour nothing is deleted (a patch showing a file may be on its way).
    expect(await a.account.boards.compact(id)).toBe(true);
    expect(server.files.size).toBe(5);
    expect(server.boardFiles.get(id)).toHaveLength(5);

    server.now += 2 * 60 * 60 * 1000;
    vi.useFakeTimers({ now: server.now, toFake: ["Date"] });
    try {
      page.edit((board) => withStrokes(board, stroke()));
      await page.save();
      expect(await a.account.boards.compact(id)).toBe(true);
    } finally {
      vi.useRealTimers();
    }
    const left = [...server.files.keys()].map((path) => path.split("/")[1].split(".")[0]).sort();
    expect(left).toEqual([shared, inTrash, inSticker, kept].map((image) => image.file.hash).sort());
    expect(left).not.toContain(gone.file.hash);
    expect(server.boardFiles.get(id)!.map((row) => row.hash)).toEqual([kept.file.hash]);
  });

  it("undo after cleanup: an image brought back uploads its file again from the device", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const image = await addImage(pageA);
    await pageA.save();
    const withImage = pageA.board;
    pageA.edit((board) => ({ ...board, images: [] }));
    await pageA.save();
    // Another device compacts hours later: the file is deleted from Storage.
    server.now += 2 * 60 * 60 * 1000;
    vi.useFakeTimers({ now: server.now, toFake: ["Date"] });
    try {
      expect(await b.account.boards.compact(id)).toBe(true);
    } finally {
      vi.useRealTimers();
    }
    expect(server.files.size).toBe(0);

    await pageA.check();
    pageA.edit(() => withImage); // undo
    await pageA.save();
    expect([...server.files.keys()]).toEqual([`${USER.id}/${image.file.hash}.png`]);
    expect(server.boardFiles.get(id)!.map((row) => row.hash)).toEqual([image.file.hash]);
    const pageB = await new Page(b, id).open();
    expect(pageB.board.images.map((item) => item.id)).toEqual([image.id]);
    expect(await b.account.files.url(image.file)).toMatch(/^blob:/);
  });
});

// ── Library ─────────────────────────────────────────────────────────────

describe("library", () => {
  const names = (device: Device) =>
    device.account.library
      .getItems()
      .map((item) => `${item.kind}:${item.name}:${item.parentId ? device.account.library.get(item.parentId)?.name : "-"}`)
      .sort();

  it("create, rename, move and delete reach the other device", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    const b = new Device(server, DEVICE_B);
    await a.load();
    await b.load();
    const folder = a.account.library.create("folder", "Maths", null);
    const canvas = a.account.library.create("canvas", "Untitled board", null);
    await a.settle();
    await b.account.library.refresh();
    expect(names(b)).toEqual(["canvas:Untitled board:-", "folder:Maths:-"]);
    expect(b.account.library.synced).toBe(true);

    a.account.library.update(canvas, { name: "Lecture 1" });
    a.account.library.update(canvas, { parentId: folder });
    await a.settle();
    await b.account.library.refresh();
    expect(names(b)).toEqual(["canvas:Lecture 1:Maths", "folder:Maths:-"]);

    // B deletes the folder: the canvas inside goes with it, on both.
    b.account.library.remove(folder);
    expect(names(b)).toEqual([]);
    await b.settle();
    await a.account.library.refresh();
    expect(names(a)).toEqual([]);
    expect(a.account.library.isDeleted(canvas)).toBe(true);
    expect(await a.db.get("boards", canvas)).toBeUndefined();
    // Soft delete: the rows are still on the server (the trash).
    expect([...server.nodes.values()].map((row) => row.deleted)).toEqual([true, true]);
    expect(server.boards.has(canvas)).toBe(true);
  });

  it("works offline, survives a restart, and a reload does not undo unsent changes", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    await a.load();
    const first = a.account.library.create("canvas", "One", null);
    await a.settle();
    a.remote.offline = true;
    const second = a.account.library.create("canvas", "Two", null);
    a.account.library.update(first, { name: "One, renamed" });
    await a.settle();
    expect(server.nodes.size).toBe(1);
    await a.restart();
    expect(names(a)).toEqual(["canvas:One, renamed:-", "canvas:Two:-"]);

    // The server answers a reload but the queue has not been sent yet.
    a.remote.offline = false;
    a.account.outbox.stop();
    await a.account.library.refresh();
    expect(names(a)).toEqual(["canvas:One, renamed:-", "canvas:Two:-"]);

    await a.restart();
    await a.account.sync("start");
    await a.settle();
    expect([...server.nodes.values()].map((row) => row.name).sort()).toEqual(["One, renamed", "Two"]);
    expect(server.boards.has(second)).toBe(true);
    a.account.dispose();
  });

  it("a canvas created offline can be drawn on at once; the node is sent before its patch", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    await a.load();
    a.remote.offline = true;
    const id = a.account.library.create("canvas", "Offline", null);
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    a.remote.offline = false;
    a.remote.calls.length = 0;
    await a.account.outbox.flush();
    await a.settle();
    expect(a.remote.calls.filter((call) => call === "insertNode" || call === "appendPatch")).toEqual(["insertNode", "appendPatch"]);
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    a.account.dispose();
  });

  it("the trash is emptied after 30 days: the canvas, its board and the files only it used", async () => {
    const { a, id, server } = await twoDevices();
    const other = a.account.library.create("canvas", "Other", null);
    const pageA = await new Page(a, id).open();
    const own = await addImage(pageA, PNG);
    const shared = await addImage(pageA, OTHER);
    await pageA.save();
    pageA.close();
    const pageOther = await new Page(a, other).open();
    pageOther.edit((board) => ({ ...board, images: [{ ...shared, id: itemId() }] }));
    await pageOther.save();
    pageOther.close();
    a.account.library.remove(id);
    await a.settle();

    const day = 24 * 60 * 60 * 1000;
    await a.account.library.purge([...server.nodes.values()], server.now + (TRASH_DAYS - 1) * day);
    expect(server.nodes.has(id)).toBe(true);
    expect(server.files.size).toBe(2);

    server.now += (TRASH_DAYS + 1) * day;
    await a.account.library.purge([...server.nodes.values()], server.now);
    expect(server.nodes.has(id)).toBe(false);
    expect(server.boards.has(id)).toBe(false);
    expect([...server.files.keys()]).toEqual([`${USER.id}/${shared.file.hash}.png`]);
    expect(own.file.hash).not.toBe(shared.file.hash);
    await a.account.library.refresh();
    expect(a.account.library.getItems().map((item) => item.id)).toEqual([other]);
  });
});

// ── Stickers ────────────────────────────────────────────────────────────

describe("stickers", () => {
  const make = (item: Stroke): Sticker => ({ createdAt: 5, height: 10, id: uuidFromName(`sticker:${item.id}`), images: [], number: 0, strokes: [item], texts: [], width: 10 });

  it("are saved to the account under the lowest free number and reach the other device", async () => {
    const { a, b, server } = await twoDevices();
    const [s1, s2] = [stroke(), stroke()];
    expect(await a.account.stickers.add(make(s1))).toBe(1);
    expect(await a.account.stickers.add(make(s2))).toBe(2);
    await a.settle();
    expect(server.stickers.size).toBe(2);
    await b.account.stickers.refresh();
    expect(b.account.stickers.list().map((sticker) => [sticker.number, sticker.strokes[0].id])).toEqual([[1, s1.id], [2, s2.id]]);

    await b.account.stickers.remove(b.account.stickers.list()[0].id);
    await b.settle();
    await a.account.stickers.refresh();
    expect(a.account.stickers.list().map((sticker) => sticker.number)).toEqual([2]);
    expect(await a.account.stickers.add(make(stroke()))).toBe(1); // the freed number
    expect([...server.stickers.values()].filter((row) => row.deleted)).toHaveLength(1);
  });

  it("a sticker saved offline is kept across a restart and sent later", async () => {
    const { a, server } = await twoDevices();
    a.remote.offline = true;
    await a.account.stickers.add(make(stroke()));
    await a.settle();
    await a.restart();
    expect(a.account.stickers.list()).toHaveLength(1);
    a.remote.offline = false;
    await a.account.sync("start");
    await a.settle();
    expect(server.stickers.size).toBe(1);
    a.account.dispose();
  });
});

// ── Import of data from before accounts ─────────────────────────────────

describe("legacy import", () => {
  const legacyBoard = JSON.parse(readFileSync(fixturePath("legacy", "board-v1.json"), "utf8")) as {
    id: string;
    meta: LegacyData["boards"] extends Map<string, infer B> ? (B extends { meta: infer M } ? M : never) : never;
    snapshot: { images: { id: string }[]; strokes: { id: string }[]; texts: { id: string }[] };
  };
  const data = (): LegacyData => ({
    boards: new Map([[legacyBoard.id, { meta: legacyBoard.meta, snapshot: legacyBoard.snapshot }]]),
    library: [
      { c: 1, d: { createdAt: 1000, name: "School", parentId: null }, id: "folder-1", k: "folder" },
      { c: 2, d: { createdAt: 2000, name: "Old notes", parentId: "folder-1" }, id: legacyBoard.id, k: "canvas" },
      { c: 3, id: "deleted-canvas", k: "canvas", x: 1 },
    ],
    stickers: [{ createdAt: 7, height: 10, id: "old-sticker", images: [], number: 3, strokes: [legacyBoard.snapshot.strokes[0]], texts: [], width: 10 }],
  });
  const convert = (device: Device) => async (src: string) => {
    const bytes = Uint8Array.from(Buffer.from(src.slice(src.indexOf(",") + 1), "base64"));
    return device.account.files.put(new Blob([bytes.buffer]), "jpeg", 96, 64);
  };

  it("brings the old library, boards and stickers into the account, ids derived from the old ones", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    await a.load();
    await a.account.importLegacy(async () => data(), convert(a));
    await a.settle();

    const items = a.account.library.getItems();
    expect(items.map((item) => `${item.kind}:${item.name}`).sort()).toEqual(["canvas:Old notes", "folder:School"]);
    const canvas = items.find((item) => item.kind === "canvas")!;
    expect(canvas.parentId).toBe(items.find((item) => item.kind === "folder")!.id);
    expect(canvas.createdAt).toBe(2000);

    const board = (await a.account.boards.stored(canvas.id))!;
    expect(board.strokes.map((item) => item.id).sort()).toEqual(legacyBoard.snapshot.strokes.map((item) => idFromLegacy(item.id)).sort());
    expect(board.texts.map((item) => item.id)).toEqual(legacyBoard.snapshot.texts.map((item) => idFromLegacy(item.id)));
    expect(board.images).toHaveLength(1);
    expect(board.images[0].file.hash).toMatch(/^[0-9a-f]{64}$/);
    expect(board.strokes.every((item) => Number.isInteger(item.precision))).toBe(true); // inferred (§4.4)
    // The old neon brush (removed before launch) comes in as pen.
    expect(legacyBoard.snapshot.strokes.some((item) => (item as unknown as { brush: string }).brush === "neon")).toBe(true);
    expect(board.strokes.every((item) => item.brush === "pen")).toBe(true);
    expect(server.boards.get(canvas.id)!.patches).toHaveLength(1);
    expect(server.files.size).toBe(1);
    expect(a.account.stickers.list().map((sticker) => sticker.number)).toEqual([3]);
  });

  it("on the free plan every old canvas arrives although the account is at its limit; then the limit is back", async () => {
    const errors = quiet();
    const server = new FakeServer();
    server.plan = { entitled: false, maxCanvases: 1 };
    const a = new Device(server, DEVICE_A);
    await a.load();
    a.account.library.create("canvas", "Mine", null);
    await a.settle();
    await a.account.importLegacy(async () => data(), convert(a));
    await a.settle();
    expect([...server.nodes.values()].filter((row) => row.kind === "canvas").map((row) => row.name).sort()).toEqual(["Mine", "Old notes"]);
    const old = [...server.nodes.values()].find((row) => row.name === "Old notes")!;
    expect(server.boards.get(old.id)!.patches).toHaveLength(1);
    expect(a.remote.calls.filter((call) => call.startsWith("legacyImport"))).toEqual(["legacyImportBegin", "legacyImportEnd"]);
    expect(a.remote.calls.indexOf("legacyImportBegin")).toBeLessThan(a.remote.calls.lastIndexOf("insertNode"));
    expect(server.importing).toBe(false);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    a.account.dispose();
    errors.mockRestore();
  });

  it("old canvases the limit refuses (the import window is used up) wait on the device, are counted, and arrive after subscribing", async () => {
    const errors = quiet();
    const server = new FakeServer();
    server.plan = { entitled: false, maxCanvases: 1 };
    server.importUsed = true;
    const a = new Device(server, DEVICE_A);
    await a.load();
    a.account.library.create("canvas", "Mine", null);
    await a.settle();
    await a.account.importLegacy(async () => data(), convert(a));
    await a.settle();
    // Refused by the server, kept on the device, and said so (the library shows the count).
    expect([...server.nodes.values()].filter((row) => row.kind === "canvas").map((row) => row.name)).toEqual(["Mine"]);
    expect(a.account.legacyRefused()).toBe(1);
    expect(a.account.library.getItems().map((item) => item.name).sort()).toEqual(["Mine", "Old notes", "School"]);
    // … across a restart.
    await a.restart();
    expect(a.account.legacyRefused()).toBe(1);

    // Subscribed: the old canvas and its content are sent.
    server.plan = { entitled: true, maxCanvases: 1 };
    await a.account.billing.refresh();
    await a.settle();
    const old = [...server.nodes.values()].find((row) => row.name === "Old notes")!;
    expect(old).toBeDefined();
    expect(server.boards.get(old.id)!.patches).toHaveLength(1);
    expect(a.account.legacyRefused()).toBe(0);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    a.account.dispose();
    errors.mockRestore();
  });

  it("a second device importing the same old data makes no duplicates", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    const b = new Device(server, DEVICE_B);
    await a.load();
    await b.load();
    await a.account.importLegacy(async () => data(), convert(a));
    await a.settle();
    // B has the same old database and has not heard from the server yet.
    await b.account.importLegacy(async () => data(), convert(b));
    await b.settle();
    await a.account.library.refresh();
    await b.account.library.refresh();

    expect(server.nodes.size).toBe(2);
    expect(server.stickers.size).toBe(1);
    expect(server.files.size).toBe(1);
    const canvas = a.account.library.getItems().find((item) => item.kind === "canvas")!;
    expect(server.boards.get(canvas.id)!.patches).toHaveLength(1); // the same patch id
    await a.account.boards.check(canvas.id);
    await b.account.boards.check(canvas.id);
    const [boardA, boardB] = [(await a.account.boards.stored(canvas.id))!, (await b.account.boards.stored(canvas.id))!];
    expect(boardA).toEqual(boardB);
    expect(boardA.strokes).toHaveLength(legacyBoard.snapshot.strokes.length);
    expect(a.account.library.getItems()).toHaveLength(2);
    expect(b.account.library.getItems()).toHaveLength(2);
  });

  it("an empty device has nothing to import", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    await a.load();
    await a.account.importLegacy(async () => null);
    await a.settle();
    expect(server.nodes.size).toBe(0);
  });
});

// Rows the server sends are plain objects; make sure the type is what we store.
const _row: NodeRow | null = null;
void _row;

// ── Phase 2b: Trash, plan limits, device ids, export ────────────────────

describe("trash", () => {
  it("restore brings a folder back with what was in it, on both devices", async () => {
    const { a, b, id, server } = await twoDevices();
    const folder = a.account.library.create("folder", "Maths", null);
    a.account.library.update(id, { parentId: folder });
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    page.close();
    a.account.library.remove(folder);
    await a.settle();
    expect(a.account.library.getItems()).toEqual([]);
    expect(a.account.library.getTrash().map((item) => [item.kind, item.name, item.inside])).toEqual([["folder", "Maths", 1]]);
    expect(server.nodes.get(folder)!.deleted_at).toBeTruthy();

    await b.account.library.refresh();
    b.account.library.restore(folder);
    await b.settle();
    expect(b.account.library.getTrash()).toEqual([]);
    expect([...server.nodes.values()].map((row) => [row.deleted, row.deleted_at])).toEqual([[false, null], [false, null]]);
    await a.account.library.refresh();
    expect(a.account.library.getItems().map((item) => item.name).sort()).toEqual(["Maths", "Shared"]);
    // The board was dropped from the device when deleted; it is fetched again.
    const again = await new Page(a, id).open();
    expect(again.board.strokes).toHaveLength(1);
  });

  it("several items move and go to the trash as one change, and Undo brings back exactly those", async () => {
    const { a, b, id, server } = await twoDevices();
    const folder = a.account.library.create("folder", "Maths", null);
    const inner = a.account.library.create("folder", "Algebra", folder);
    const other = a.account.library.create("canvas", "Other", null);
    const before = a.account.library.create("canvas", "Already deleted", folder);
    a.account.library.remove(before);
    await a.settle();
    // Moving a folder into its own subfolder is refused, and nothing changes.
    expect(a.account.library.moveMany([id, folder], inner)).toBeNull();
    expect(a.account.library.get(id)?.parentId).toBeNull();
    // Two boards into the folder: both queued in one step, one entry each.
    const queued = a.account.outbox.pendingOps().length;
    expect(a.account.library.moveMany([id, other], folder)).toBe(2);
    expect(a.account.outbox.pendingOps().length - queued).toBe(2);
    await a.settle();
    expect([server.nodes.get(id)!.parent_id, server.nodes.get(other)!.parent_id]).toEqual([folder, folder]);

    // Delete the folder and a board inside it: the folder carries everything.
    const changed = a.account.library.removeMany([folder, id]);
    expect(changed.sort()).toEqual([folder, inner, id, other].sort());
    expect(a.account.library.canvasesAmong(changed)).toBe(2);
    await a.settle();
    expect(a.account.library.getItems()).toEqual([]);
    await b.account.library.refresh();
    expect(b.account.library.getItems()).toEqual([]);

    a.account.library.undoRemove(changed);
    await a.settle();
    expect(a.account.library.getItems().map((item) => item.name).sort()).toEqual(["Algebra", "Maths", "Other", "Shared"]);
    // What was in the Trash before the delete stays there.
    expect(a.account.library.isDeleted(before)).toBe(true);
    expect(a.account.library.get(id)?.parentId).toBe(folder);
    await b.account.library.refresh();
    expect(b.account.library.getItems()).toHaveLength(4);
  });

  it("an item whose folder is gone comes back at the top level", async () => {
    const { a, id } = await twoDevices();
    const folder = a.account.library.create("folder", "Gone", null);
    a.account.library.update(id, { parentId: folder });
    a.account.library.remove(id);
    a.account.library.remove(folder);
    await a.settle();
    // One entry: the canvas is inside the deleted folder.
    expect(a.account.library.getTrash().map((item) => [item.name, item.inside])).toEqual([["Gone", 1]]);
    a.account.library.restore(id);
    await a.settle();
    expect(a.account.library.get(id)?.parentId).toBeNull();
  });

  it("delete now removes the canvas, its board and the files only it used; empty trash takes the rest", async () => {
    const { a, id, server } = await twoDevices();
    const other = a.account.library.create("canvas", "Other", null);
    const third = a.account.library.create("canvas", "Third", null);
    const pageA = await new Page(a, id).open();
    const own = await addImage(pageA, PNG);
    const shared = await addImage(pageA, OTHER);
    await pageA.save();
    pageA.close();
    const pageOther = await new Page(a, other).open();
    pageOther.edit((board) => ({ ...board, images: [{ ...shared, id: itemId() }] }));
    await pageOther.save();
    pageOther.close();
    server.now += 2 * 60 * 60 * 1000; // past the one-hour grace for new files
    a.account.library.remove(id);
    a.account.library.remove(third);
    await a.settle();

    a.account.library.purgeNow(id);
    expect(a.account.library.getTrash().map((item) => item.name)).toEqual(["Third"]);
    await a.settle();
    expect(server.nodes.has(id)).toBe(false);
    expect(server.boards.has(id)).toBe(false);
    expect([...server.files.keys()]).toEqual([`${USER.id}/${shared.file.hash}.png`]);
    expect(own.file.hash).not.toBe(shared.file.hash);

    a.account.library.emptyTrash();
    await a.settle();
    expect([...server.nodes.keys()]).toEqual([other]);
    await a.account.library.refresh();
    expect(a.account.library.getItems().map((item) => item.id)).toEqual([other]);
    expect(a.account.library.getTrash()).toEqual([]);
  });

  it("a purge made offline is not undone by a reload and is sent later", async () => {
    const { a, id, server } = await twoDevices();
    a.account.library.remove(id);
    await a.settle();
    a.remote.offline = true;
    a.account.library.purgeNow(id);
    await a.settle();
    a.remote.offline = false;
    a.account.outbox.stop();
    await a.account.library.refresh();
    expect(a.account.library.getTrash()).toEqual([]);
    expect(server.nodes.has(id)).toBe(true);
    await a.restart();
    await a.account.sync("start");
    await a.settle();
    expect(server.nodes.has(id)).toBe(false);
    a.account.dispose();
  });
});

describe("plan limits", () => {
  it("billing off: nothing is limited and nothing about buying is on", async () => {
    const { a } = await twoDevices();
    await a.account.billing.refresh();
    expect(a.account.billing.enabled).toBe(false);
    expect(a.account.billing.limited).toBe(false);
    expect(a.account.billing.canAddCanvases(1000)).toBe(true);
  });

  it("the free plan's limit is known before trying; a subscription lifts it", async () => {
    const { a, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 3 };
    await a.account.billing.refresh();
    expect(a.account.billing.enabled).toBe(true);
    expect(a.account.billing.canAddCanvases(2)).toBe(true);
    expect(a.account.billing.canAddCanvases(3)).toBe(false);
    expect(a.account.billing.canAddCanvases(1, 3)).toBe(false);
    // Known offline too, from the device's copy.
    await a.restart();
    expect(a.account.billing.canAddCanvases(3)).toBe(false);
    server.plan = { entitled: true, maxCanvases: 3 };
    await a.account.billing.refresh();
    expect(a.account.billing.canAddCanvases(3)).toBe(true);
    a.account.dispose();
  });

  it("a canvas the server refuses is kept on the device with its drawing, and sent once subscribed", async () => {
    const errors = quiet();
    const { a, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 1 };
    // Made offline, so the device could not know: the server refuses it later.
    const held = a.account.library.create("canvas", "Second", null);
    const page = await new Page(a, held).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    page.close();
    expect(server.nodes.has(held)).toBe(false);
    expect(a.account.outbox.state.failed).toBeGreaterThanOrEqual(2);
    expect(a.account.outbox.failedEntries().map((entry) => entry.code)).toContain("PT402");
    expect(a.account.library.get(held)?.name).toBe("Second");
    // Editing and saving the canvas it already has still works.
    expect(a.account.outbox.state.pending).toBe(0);

    server.plan = { entitled: true, maxCanvases: 1 };
    await a.account.billing.refresh();
    await a.settle();
    expect(server.nodes.has(held)).toBe(true);
    expect(server.boards.get(held)!.patches).toHaveLength(1);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    errors.mockRestore();
  });

  it("a restore the server refuses goes back to the Trash", async () => {
    const errors = quiet();
    const { a, id, server } = await twoDevices();
    a.account.library.remove(id);
    const other = a.account.library.create("canvas", "Other", null);
    await a.settle();
    server.plan = { entitled: false, maxCanvases: 1 };
    a.account.library.restore(id);
    await a.settle();
    await new Promise((resolve) => setTimeout(resolve, 0));
    expect(a.account.library.getItems().map((item) => item.id)).toEqual([other]);
    expect(a.account.library.getTrash().map((item) => item.id)).toEqual([id]);
    expect(server.nodes.get(id)!.deleted).toBe(true);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    errors.mockRestore();
  });

  it("a lapsed account within the limit keeps editing, deleting and purging what it has", async () => {
    const { a, id, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 1 };
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    page.close();
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    a.account.library.update(id, { name: "Renamed" });
    a.account.library.remove(id);
    await a.settle();
    expect(server.nodes.get(id)).toMatchObject({ deleted: true, name: "Renamed" });
    a.account.library.purgeNow(id);
    await a.settle();
    expect(server.nodes.size).toBe(0);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
  });
});

describe("read-only canvases on the free plan", () => {
  it("the device knows which canvases are read-only, also offline; a rename is not even tried", async () => {
    const { a, id, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 1 };
    server.readOnly.add(id);
    await a.account.billing.refresh();
    expect(a.account.billing.isReadOnly(id)).toBe(true);
    a.account.library.update(id, { name: "New name", sortOrder: 9 });
    await a.settle();
    expect(a.account.library.get(id)).toMatchObject({ name: "Shared", sortOrder: 9 });
    expect(server.nodes.get(id)).toMatchObject({ name: "Shared", sort_order: 9 });
    await a.restart();
    expect(a.account.billing.isReadOnly(id)).toBe(true);
    // Billing off: the list means nothing.
    server.plan = null;
    await a.account.billing.refresh();
    expect(a.account.billing.isReadOnly(id)).toBe(false);
    a.account.dispose();
  });

  it("an edit the server refuses stays on the device, does not hold the queue up, is exported, and is sent after subscribing", async () => {
    const errors = quiet();
    const { a, b, id, server } = await twoDevices();
    const other = a.account.library.create("canvas", "Other", null);
    await a.settle();
    server.plan = { entitled: false, maxCanvases: 1 };
    // The plan ended and this device has not heard: it still edits.
    server.readOnly.add(id);
    const page = await new Page(a, id).open();
    const drawn = stroke();
    page.edit((board) => withStrokes(board, drawn));
    await page.save();
    page.close();
    await new Promise((resolve) => setTimeout(resolve, 0));

    expect(server.boards.get(id)!.patches).toHaveLength(0);
    expect(a.account.outbox.failedEntries().map((entry) => entry.code)).toEqual(["PT403"]);
    expect(a.account.unsyncedReadOnly(id)).toBe(true);
    expect(a.account.unsyncedReadOnly(other)).toBe(false);
    // The refusal made the device ask: now it knows.
    expect(a.account.billing.isReadOnly(id)).toBe(true);
    // The queue moved on: the editable canvas saves as usual.
    const second = await new Page(a, other).open();
    second.edit((board) => withStrokes(board, stroke()));
    await second.save();
    second.close();
    expect(server.boards.get(other)!.patches).toHaveLength(1);
    // The device's copy has the stroke, across a restart and a change check …
    await a.restart();
    await a.account.boards.check(id);
    expect(ids((await a.account.boards.stored(id))!)).toEqual([drawn.id]);
    expect(a.account.unsyncedReadOnly(id)).toBe(true);
    // … and so does this device's export; the other device never saw it.
    const chunks: Uint8Array[] = [];
    await exportAccount(a.account, { write: (chunk) => void chunks.push(chunk.slice()) });
    const files = unzip(Uint8Array.from(Buffer.concat(chunks)));
    expect(boardOfRecords(decodeSnapshot(files.get("boards/Shared.acb")!)).strokes.map((item) => item.id)).toEqual([drawn.id]);
    await b.account.boards.check(id);
    expect((await b.account.boards.stored(id))?.strokes ?? []).toHaveLength(0);

    // Subscribed: the refused save is sent.
    server.plan = { entitled: true, maxCanvases: 1 };
    await a.account.billing.refresh();
    await a.settle();
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    expect(a.account.unsyncedReadOnly(id)).toBe(false);
    await b.account.boards.check(id);
    expect(ids((await b.account.boards.stored(id))!)).toEqual([drawn.id]);
    a.account.dispose();
    errors.mockRestore();
  });

  it("a refused save is also sent when the canvas stops being read-only without a subscription", async () => {
    const errors = quiet();
    const { a, id, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 1 };
    server.readOnly.add(id);
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    page.close();
    await new Promise((resolve) => setTimeout(resolve, 0));
    await a.settle();
    expect(a.account.outbox.state.failed).toBe(1);
    // The account got down to the limit: the server's list is empty again.
    server.readOnly.clear();
    await a.account.billing.refresh();
    await a.settle();
    expect(server.boards.get(id)!.patches).toHaveLength(1);
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    errors.mockRestore();
  });

  it("a rename the server refuses is taken back; delete still works", async () => {
    const errors = quiet();
    const { a, id, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 1 };
    server.readOnly.add(id);
    // This device has not heard yet.
    a.account.library.update(id, { name: "New name" });
    await a.settle();
    await new Promise((resolve) => setTimeout(resolve, 0));
    await a.settle();
    expect(server.nodes.get(id)!.name).toBe("Shared");
    expect(a.account.library.get(id)!.name).toBe("Shared");
    expect(a.account.outbox.state).toEqual({ failed: 0, pending: 0 });
    a.account.library.remove(id);
    await a.settle();
    expect(server.nodes.get(id)!.deleted).toBe(true);
    errors.mockRestore();
  });
});

describe("device ids", () => {
  it("belong to one account's database: two accounts in one browser stamp their patches differently", async () => {
    const stampsOf = async (userId: string) => {
      // What sign-in does: the account's own database, and an id from it.
      const db = new MemoryDb();
      const device = await acquireDeviceId(db);
      expect(await acquireDeviceId(db)).toBe(device);
      expect(await db.get("meta", "devices")).toEqual([device]);
      const server = new FakeServer();
      const remote = new FakeRemote(server, userId);
      const account = new Account({ email: "x@example.test", id: userId }, db, remote, device, () => {});
      await account.load();
      const id = account.library.create("canvas", "One", null);
      const opened = account.boards.open(id);
      const board = await opened.board;
      account.boards.attach(id, { applyRemote: () => {}, getBoard: () => board });
      account.boards.commitLocal(id, withStrokes(board, stroke()));
      account.boards.saveNow(false);
      await account.outbox.flush();
      await account.boards.idle(id);
      await account.outbox.flush();
      const patch = server.boards.get(id)!.patches[0];
      const records = decodeMessage(await inflateMessage(patch.body));
      account.dispose();
      return { device, stamps: (records.kind === "patch" ? records.records : []).map((record) => [record.p, record.op]) };
    };
    const first = await stampsOf("11111111-1111-4111-8111-111111111111");
    const second = await stampsOf("22222222-2222-4222-8222-222222222222");
    expect(first.device).toMatch(/^[0-9a-f]{16}$/);
    expect(first.stamps).toEqual([[first.device, first.device]]);
    expect(second.stamps).toEqual([[second.device, second.device]]);
    expect(second.device).not.toBe(first.device);
  });

  it("signing in again after the database was deleted gives a new id", async () => {
    const db = new MemoryDb();
    const before = await acquireDeviceId(db);
    await db.destroy();
    // A new sign-in opens a new database object.
    const after = await acquireDeviceId(new MemoryDb());
    expect(after).not.toBe(before);
  });
});

/** The entries of a zip, read from its central directory. */
function unzip(bytes: Uint8Array): Map<string, Uint8Array> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const end = bytes.length - 22;
  expect(view.getUint32(end, true)).toBe(0x06054b50);
  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  const out = new Map<string, Uint8Array>();
  for (let n = 0; n < count; n += 1) {
    expect(view.getUint32(at, true)).toBe(0x02014b50);
    const method = view.getUint16(at + 10, true);
    const crc = view.getUint32(at + 16, true);
    const packed = view.getUint32(at + 20, true);
    const size = view.getUint32(at + 24, true);
    const nameLength = view.getUint16(at + 28, true);
    const extra = view.getUint16(at + 30, true);
    const local = view.getUint32(at + 42, true);
    const name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + nameLength));
    const dataAt = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
    const raw = bytes.subarray(dataAt, dataAt + packed);
    const data = method === 8 ? new Uint8Array(inflateRawSync(raw)) : raw.slice();
    expect(data.length).toBe(size);
    expect(crc32(data)).toBe(crc);
    out.set(name, data);
    at += 46 + nameLength + extra + view.getUint16(at + 32, true);
  }
  return out;
}

describe("account export", () => {
  it("holds every canvas as .acb and JSON, the library, the stickers and every picture", async () => {
    const { a, id, server } = await twoDevices();
    const folder = a.account.library.create("folder", "Maths: week 1/2", null);
    const inFolder = a.account.library.create("canvas", "Shared", folder); // the same name as the first
    const trashed = a.account.library.create("canvas", "Old", null);
    const s1 = stroke();
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, s1));
    const image = await addImage(page, PNG);
    await page.save();
    page.close();
    const s2 = stroke();
    const page2 = await new Page(a, trashed).open();
    page2.edit((board) => withStrokes(board, s2));
    await page2.save();
    page2.close();
    a.account.library.remove(trashed);
    const s3 = stroke();
    await a.account.stickers.add({ createdAt: 5, height: 10, id: uuidFromName("sticker:export"), images: [], number: 0, strokes: [s3], texts: [], width: 10 });
    await a.settle();

    // Another device exports: it has seen none of the boards or pictures.
    const b = new Device(server, DEVICE_B);
    await b.load();
    const chunks: Uint8Array[] = [];
    const progress: number[] = [];
    const manifest = await exportAccount(
      b.account,
      { write: (chunk) => void chunks.push(chunk.slice()) },
      ({ done, total }) => {
        expect(done).toBeLessThanOrEqual(total);
        progress.push(done);
      },
      new Date("2026-12-02T10:00:00Z")
    );
    const files = unzip(Uint8Array.from(Buffer.concat(chunks)));
    expect([...files.keys()].sort()).toEqual(
      [
        "README.txt",
        "boards/Maths week 1 2/Shared.acb",
        "boards/Maths week 1 2/Shared.json",
        "boards/Shared.acb",
        "boards/Shared.json",
        `files/${image.file.hash}.png`,
        "library.json",
        "recently-deleted/Old.acb",
        "recently-deleted/Old.json",
        `stickers/sticker-1-${uuidFromName("sticker:export").slice(0, 8)}.acb`,
        "stickers.json",
      ].sort()
    );
    expect(progress.at(-1)).toBe(progress.length);

    // The .acb is a snapshot message in the documented format and round-trips through the codec.
    const acb = files.get("boards/Shared.acb")!;
    const decoded = decodeSnapshot(acb);
    expect(toHex(encodeSnapshot(decoded))).toBe(toHex(acb));
    const board = boardOfRecords(decoded);
    expect(board.strokes.map((item) => item.id)).toEqual([s1.id]);
    expect(board.images.map((item) => item.file.hash)).toEqual([image.file.hash]);
    // The JSON form is the same board.
    const json = JSON.parse(new TextDecoder().decode(files.get("boards/Shared.json")!));
    expect(json).toMatchObject({ format: "altu-draw-board", id, name: "Shared", version: 1 });
    expect(json.board.strokes).toEqual(JSON.parse(JSON.stringify(board.strokes)));
    expect(json.board.images[0].file.hash).toBe(image.file.hash);
    // The picture's bytes are the ones its name promises.
    expect(await sha256Hex(files.get(`files/${image.file.hash}.png`)!)).toBe(image.file.hash);
    // A canvas in the Trash is there too, apart.
    expect(boardOfRecords(decodeSnapshot(files.get("recently-deleted/Old.acb")!)).strokes.map((item) => item.id)).toEqual([s2.id]);
    // Stickers: a content message, and JSON.
    const sticker = decodeMessage(files.get(`stickers/sticker-1-${uuidFromName("sticker:export").slice(0, 8)}.acb`)!);
    expect(sticker.kind).toBe("content");
    expect(JSON.parse(new TextDecoder().decode(files.get("stickers.json")!)).stickers[0].strokes[0].id).toBe(s3.id);
    // The library tree, with where each canvas's files are.
    const library = JSON.parse(new TextDecoder().decode(files.get("library.json")!));
    expect(library).toEqual(JSON.parse(JSON.stringify(manifest)));
    expect(library.format).toBe("altu-draw-export");
    const node = (nodeId: string) => library.nodes.find((entry: { id: string }) => entry.id === nodeId);
    expect(node(folder)).toMatchObject({ acb: null, kind: "folder", name: "Maths: week 1/2", parent_id: null });
    expect(node(inFolder)).toMatchObject({ acb: "boards/Maths week 1 2/Shared.acb", deleted: false, parent_id: folder });
    expect(node(id)).toMatchObject({ acb: "boards/Shared.acb", json: "boards/Shared.json" });
    expect(node(trashed)).toMatchObject({ acb: "recently-deleted/Old.acb", deleted: true });
  });

  it("works on a lapsed account and offline from the device's copy", async () => {
    const { a, id, server } = await twoDevices();
    server.plan = { entitled: false, maxCanvases: 0 };
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    page.close();
    a.remote.offline = true;
    const chunks: Uint8Array[] = [];
    await exportAccount(a.account, { write: (chunk) => void chunks.push(chunk.slice()) });
    const files = unzip(Uint8Array.from(Buffer.concat(chunks)));
    expect(boardOfRecords(decodeSnapshot(files.get("boards/Shared.acb")!)).strokes).toHaveLength(1);
  });

  it("zip names are safe and unique", () => {
    expect(safeName('a/b\\c:d*e?"f<g>h|', "x")).toBe("a b c d e f g h");
    expect(safeName("  ..  ", "Canvas")).toBe("Canvas");
    const names = new PathNames();
    expect(names.take("boards/", "A", [".acb", ".json"])).toBe("boards/A");
    expect(names.take("boards/", "a", [".acb", ".json"])).toBe("boards/a (2)");
  });
});

// ── Board background (spec §13, board-format §6.4) ──────────────────────

describe("boards: background", () => {
  const paper = { ...DEFAULT_BACKGROUND, color: "#ffffff", pattern: "dot" as const };
  const records = async (server: FakeServer, id: string) =>
    (await serverRecords(server, id)).flatMap((set) => (set.kind === "content" ? [] : set.records));

  it("a new canvas starts with the device's background, sent as its first patch, and opens with it elsewhere", async () => {
    const server = new FakeServer();
    const a = new Device(server, DEVICE_A);
    const b = new Device(server, DEVICE_B);
    await a.load();
    await b.load();
    const id = a.account.library.create("canvas", "Paper", null, paper);
    const local = await new Page(a, id).open();
    expect(local.board.background).toEqual(paper);
    local.close();
    await a.settle();
    expect((await records(server, id)).map((record) => [record.k, record.id])).toEqual([["background", BACKGROUND_ID]]);
    await b.account.library.refresh();
    const remote = await new Page(b, id).open();
    expect(remote.board.background).toEqual(paper);
  });

  it("a canvas without one stores nothing for it: the board's bytes are as before", async () => {
    const { a, id, server } = await twoDevices();
    const page = await new Page(a, id).open();
    page.edit((board) => withStrokes(board, stroke()));
    await page.save();
    expect((await records(server, id)).map((record) => record.k)).toEqual(["stroke"]);
    expect(page.board.background).toBeUndefined();
  });

  it("a change is one record, reaches the other device, and survives clearing the board", async () => {
    const { a, b, id, server } = await twoDevices();
    const pageA = await new Page(a, id).open();
    const pageB = await new Page(b, id).open();
    pageA.edit((board) => ({ ...withStrokes(board, stroke()), background: paper }));
    await pageA.save();
    await pageB.check();
    expect(pageB.board.background).toEqual(paper);

    // B clears the board: the strokes go, the background stays.
    pageB.edit((board) => ({ ...board, images: [], strokes: [], texts: [] }));
    await pageB.save();
    await pageA.check();
    expect(pageA.board.strokes).toEqual([]);
    expect(pageA.board.background).toEqual(paper);

    // Changing it again rewrites the same record (same id, creation stamp kept).
    const lined = { ...paper, pattern: "lined" as const, margin: true };
    pageB.edit((board) => ({ ...board, background: lined }));
    await pageB.save();
    await pageA.check();
    expect(pageA.board.background).toEqual(lined);
    const written = (await records(server, id)).filter((record) => record.k === "background");
    expect(written.map((record) => record.id)).toEqual([BACKGROUND_ID, BACKGROUND_ID]);
    expect(new Set(written.map((record) => `${record.oc}/${record.op}`)).size).toBe(1);
  });
});
