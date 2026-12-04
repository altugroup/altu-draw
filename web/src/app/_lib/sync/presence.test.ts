// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { BoardEngine } from "../board/engine/BoardEngine";
import type { Board } from "../board/types";
import { LivePresence } from "../store/livePresence";
import {
  avatarStack,
  CursorSender,
  liveEditors,
  pastEditorLimit,
  PresenceThrottle,
  readCursor,
  softLock,
  type CursorMessage,
  type PresenceEntry,
} from "./presence";
import { DEFAULT_TUNING, DeviceSends, tuningFrom, type BoardChannel, type Clock, type PresenceState } from "./realtime";

function manualClock() {
  let now = 0;
  let timers: { at: number; run: () => void }[] = [];
  const clock: Clock = {
    clear: (timer) => {
      timers = timers.filter((entry) => entry !== timer);
    },
    later: (run, ms) => {
      const timer = { at: now + ms, run };
      timers.push(timer);
      return timer;
    },
    now: () => now,
  };
  const to = (end: number) => {
    for (;;) {
      const next = timers.filter((entry) => entry.at <= end).sort((a, b) => a.at - b.at)[0];
      if (!next) break;
      timers = timers.filter((entry) => entry !== next);
      now = next.at;
      next.run();
    }
    now = Math.max(now, end);
  };
  return { clock, to };
}

const entry = (userId: string, deviceId: string, role: PresenceEntry["role"], since: number, editingTextId: string | null = null): PresenceEntry => ({
  deviceId,
  editingTextId,
  key: `${userId}:${deviceId}`,
  role,
  since,
  userId,
});

describe("presence throttle (§4.6)", () => {
  it("tracks the first change at once and folds later ones into one call at the 2 s mark", () => {
    const { clock, to } = manualClock();
    const tracked: { at: number; tool: string }[] = [];
    const throttle = new PresenceThrottle<{ tool: string }>((p) => tracked.push({ at: clock.now(), tool: p.tool }), () => 2000, clock);
    throttle.joined({ tool: "draw" });
    to(5000);
    throttle.set({ tool: "text" });
    to(5100);
    throttle.set({ tool: "select" });
    to(5200);
    throttle.set({ tool: "fill" });
    to(9000);
    expect(tracked).toEqual([
      { at: 5000, tool: "text" },
      { at: 7000, tool: "fill" },
    ]);
  });

  it("never tracks an unchanged entry", () => {
    const { clock, to } = manualClock();
    let calls = 0;
    const throttle = new PresenceThrottle<{ tool: string }>(() => (calls += 1), () => 2000, clock);
    throttle.joined({ tool: "draw" });
    to(3000);
    throttle.set({ tool: "draw" });
    expect(calls).toBe(0);
  });
});

describe("cursor throttle (§4.3)", () => {
  const view = { h: 800, w: 1200, x: 0, y: 0 };
  const open = { canBroadcast: true, others: 1, room: 2, visible: true };

  function sender(tuning = DEFAULT_TUNING) {
    const { clock, to } = manualClock();
    const sent: { at: number; message: CursorMessage }[] = [];
    const cursor = new CursorSender("u:d", (message) => sent.push({ at: clock.now(), message }), () => tuning, clock);
    cursor.setGate(open);
    cursor.camera(view);
    return { cursor, sent, to };
  }

  it("sends at most CURSOR_HZ a second while the pointer moves", () => {
    const { cursor, sent, to } = sender();
    for (let t = 0; t <= 3000; t += 16) {
      to(t);
      cursor.pointer({ x: t / 4, y: 100 }, { x: t / 4, y: 100 }, null);
    }
    to(4000);
    const times = sent.map((item) => item.at);
    for (let i = 1; i < times.length; i += 1) expect(times[i] - times[i - 1]).toBeGreaterThanOrEqual(500);
    expect(sent.length).toBeLessThanOrEqual(7);
    expect(sent.length).toBeGreaterThanOrEqual(6);
  });

  it("skips moves under CURSOR_MIN_MOVE_PX and stops after CURSOR_IDLE_MS still", () => {
    const { cursor, sent, to } = sender();
    cursor.pointer({ x: 100, y: 100 }, { x: 1, y: 1 }, null);
    to(600);
    cursor.pointer({ x: 102, y: 101 }, { x: 1, y: 1 }, null);
    to(5000);
    expect(sent).toHaveLength(1);
  });

  it("sends nothing to an empty room, when hidden, for a viewer, or above CURSOR_ROOM_MAX", () => {
    for (const gate of [
      { ...open, others: 0, room: 1 },
      { ...open, visible: false },
      { ...open, canBroadcast: false },
      { ...open, others: 8, room: 9 },
    ]) {
      const { cursor, sent, to } = sender();
      cursor.setGate(gate);
      cursor.pointer({ x: 10, y: 10 }, { x: 10, y: 10 }, null);
      to(2000);
      expect(sent).toEqual([]);
    }
  });

  it("follows the server's tuning", () => {
    const { cursor, sent, to } = sender(tuningFrom({ CURSOR_HZ: 10 }));
    for (let t = 0; t <= 1000; t += 20) {
      to(t);
      cursor.pointer({ x: t, y: 0 }, { x: t, y: 0 }, null);
    }
    expect(sent.length).toBeGreaterThanOrEqual(10);
  });

  it("reads what it sends and refuses what it does not know", () => {
    const { cursor, sent } = sender();
    cursor.pointer({ x: 10, y: 10 }, { x: 1.23456, y: 2 }, { hover: true, x: 1.23456, y: 2 });
    expect(readCursor(JSON.parse(JSON.stringify(sent[0].message)))).toEqual(sent[0].message);
    expect(sent[0].message.x).toBe(1.235);
    expect(readCursor({ ...sent[0].message, v: 2 })).toBeNull();
    expect(readCursor({ ...sent[0].message, x: "1" })).toBeNull();
    expect(readCursor({ ...sent[0].message, key: undefined })).toBeNull();
  });
});

describe("live editors (§6.1)", () => {
  const room = [entry("bob", "b1", "editor", 200), entry("ann", "a1", "owner", 900), entry("cid", "c1", "editor", 100), entry("vic", "v1", "viewer", 1)];

  it("puts the owner first, then editors by since; viewers do not count", () => {
    expect(liveEditors(room, 10)).toEqual(["ann", "cid", "bob"]);
  });

  it("makes the editor past the limit read-only, and frees the place when someone leaves", () => {
    expect(pastEditorLimit(room, "bob", 2)).toBe(true);
    expect(pastEditorLimit(room.filter((e) => e.userId !== "cid"), "bob", 2)).toBe(false);
    expect(pastEditorLimit(room, "vic", 1)).toBe(false);
  });

  it("stacks avatars without this person, five at most", () => {
    const many = ["a", "b", "c", "d", "e", "f", "g"].map((user, i) => entry(user, "x", "editor", i));
    expect(avatarStack(many, "a")).toEqual({ more: 1, shown: ["b", "c", "d", "e", "f"] });
  });
});

describe("text box soft lock (§6.2)", () => {
  it("locks a box another entry edits, including this person on another device", () => {
    const entries = [entry("bob", "b1", "editor", 1, "t1"), entry("bob", "b2", "editor", 2)];
    expect(softLock(entries, "t1", "bob:b2")).toEqual({ key: "bob:b1", userId: "bob" });
    expect(softLock(entries, "t1", "bob:b1")).toBeNull();
    expect(softLock(entries, "t2", "bob:b2")).toBeNull();
  });
});

// ── The store's presence and the engine's lock ──

function fakeChannel() {
  const tracked: PresenceState[] = [];
  const sent: { event: string; payload: object }[] = [];
  const channel: BoardChannel = {
    leave: () => {},
    peers: () => [],
    refreshToken: () => {},
    send: (event, payload) => sent.push({ event, payload }),
    state: "joined",
    track: (presence) => tracked.push(presence),
  };
  return { channel, sent, tracked };
}

const presence = (userId: string, deviceId: string, role: PresenceState["role"], since: number, editingTextId: string | null = null): PresenceState => ({
  colourIndex: 1,
  device: "web",
  deviceId,
  displayName: `Fake ${userId}`,
  editingTextId,
  following: null,
  role,
  since,
  tool: "draw",
  userId,
  v: 1,
});

describe("LivePresence", () => {
  const make = (rows: { colour: number; display_name: string; role: string; status: string; user_id: string }[] | null) => {
    const { clock, to } = manualClock();
    const fake = fakeChannel();
    const room = new LivePresence({
      boardId: "b",
      canBroadcast: () => true,
      channel: fake.channel,
      clock,
      joined: () => true,
      maxLiveEditors: () => 2,
      nodePeople: () => (rows ? Promise.resolve(rows as never) : new Promise(() => {})),
      onChange: () => {},
      own: presence("me", "m1", "editor", 500),
      sends: new DeviceSends(fake.channel.send, DEFAULT_TUNING, clock),
      tuning: () => DEFAULT_TUNING,
      visible: () => true,
    });
    return { fake, room, to };
  };

  it("shows names and colours from node_people, never from presence, and hides people it does not list", async () => {
    const { room } = make([
      { colour: 5, display_name: "Anna Lind", role: "owner", status: "member", user_id: "ann" },
      { colour: 2, display_name: "Me", role: "editor", status: "member", user_id: "me" },
    ]);
    await Promise.resolve();
    await Promise.resolve();
    room.setPeers([presence("ann", "a1", "editor", 10), presence("eve", "e1", "owner", 1)]);
    expect(room.person("ann")).toEqual({ colour: 5, name: "Anna Lind", role: "owner" });
    expect(room.person("eve")).toBeNull();
    expect(room.entries().map((e) => e.userId)).toEqual(["me", "ann"]);
  });

  it("applies the live-editor limit and the soft lock from presence", () => {
    const { room } = make(null);
    room.setPeers([presence("ann", "a1", "owner", 900), presence("cid", "c1", "editor", 100, "t1")]);
    expect(room.editorLimit()).toEqual({ count: 2, past: true });
    expect(room.lockOf("t1")?.userId).toBe("cid");
    room.setPeers([presence("ann", "a1", "owner", 900)]);
    expect(room.editorLimit().past).toBe(false);
    expect(room.lockOf("t1")).toBeNull();
  });

  it("tracks the editing box through the throttle and sends cursors only with others present", () => {
    const { fake, room, to } = make(null);
    room.camera({ h: 100, w: 100, x: 0, y: 0 });
    room.pointer({ x: 10, y: 10 }, { x: 10, y: 10 }, null);
    expect(fake.sent).toEqual([]);
    room.setPeers([presence("ann", "a1", "owner", 900)]);
    room.pointer({ x: 30, y: 10 }, { x: 30, y: 10 }, null);
    expect(fake.sent.map((item) => item.event)).toEqual(["cursor"]);
    to(3000);
    room.setLocal({ editingTextId: "t9" });
    expect(fake.tracked.at(-1)?.editingTextId).toBe("t9");
  });

  it("keeps cursors only of people in presence", () => {
    const { room } = make(null);
    room.setPeers([presence("ann", "a1", "owner", 900)]);
    room.receiveCursor({ key: "ann:a1", tip: null, v: 1, view: { h: 1, w: 1, x: 0, y: 0 }, x: 5, y: 5 });
    room.receiveCursor({ key: "eve:e1", tip: null, v: 1, view: { h: 1, w: 1, x: 0, y: 0 }, x: 5, y: 5 });
    expect(room.visibleCursors().map((c) => c.userId)).toEqual(["ann"]);
    room.setPeers([]);
    expect(room.visibleCursors()).toEqual([]);
  });
});

describe("LivePresence live strokes (§4.3 live, §6.3)", () => {
  const make = () => {
    const { clock, to } = manualClock();
    const fake = fakeChannel();
    const room = new LivePresence({
      boardId: "b",
      canBroadcast: () => true,
      channel: fake.channel,
      clock,
      joined: () => true,
      maxLiveEditors: () => 10,
      nodePeople: () => new Promise(() => {}),
      onChange: () => {},
      own: presence("me", "m1", "editor", 500),
      sends: new DeviceSends(fake.channel.send, DEFAULT_TUNING, clock),
      tuning: () => DEFAULT_TUNING,
      visible: () => true,
    });
    return { fake, room, to };
  };
  const style = { brush: "pen" as const, color: "#ffffff", opacity: 1, width: 2 };

  it("streams a stroke while others are present, with no cursor meanwhile", () => {
    const { fake, room, to } = make();
    room.setPeers([presence("ann", "a1", "owner", 900)]);
    room.camera({ h: 100, w: 100, x: 0, y: 0 });
    const points = [{ x: 1, y: 1 }];
    room.strokeStart("3f9c0a1b2c3d4e5f", style, { kind: "freehand", points }, points[0]);
    for (let k = 1; k < 20; k += 1) {
      to(k * 20);
      points.push({ x: 1 + k * 2, y: 1 });
      room.strokeUpdate("3f9c0a1b2c3d4e5f", { kind: "freehand", points }, points[k]);
      room.pointer({ x: points[k].x, y: 1 }, points[k], null);
    }
    expect(fake.sent.map((item) => item.event)).toEqual(["live"]);
    room.strokeEnd("3f9c0a1b2c3d4e5f", "commit");
    // The end marker, then the cursor again (the pointer moved while drawing).
    expect(fake.sent.map((item) => item.event)).toEqual(["live", "live", "cursor"]);
    expect(fake.sent[0].payload).toMatchObject({ key: "me:m1", n: 0 });
    expect(fake.sent[1].payload).toMatchObject({ end: "commit", n: 1, points: [] });
  });

  it("sends nothing alone on the board", () => {
    const { fake, room, to } = make();
    const points = [{ x: 1, y: 1 }];
    room.strokeStart("3f9c0a1b2c3d4e5f", style, { kind: "freehand", points }, points[0]);
    to(300);
    points.push({ x: 9, y: 9 });
    room.strokeUpdate("3f9c0a1b2c3d4e5f", { kind: "freehand", points }, points[1]);
    to(600);
    room.strokeEnd("3f9c0a1b2c3d4e5f", "abandon");
    expect(fake.sent).toEqual([]);
  });

  it("draws ghosts only for people in presence, and drops one when its record merges", () => {
    const { room, to } = make();
    room.setPeers([presence("ann", "a1", "owner", 900)]);
    const batch = (key: string, id: string) => ({
      end: false, id, key, n: 0, points: [[5, 5, 0]], shape: null,
      style: { brush: "pen", color: "#ff0000", fill: null, opacity: 1, width: 3 }, t0: 1, tip: { hover: false, x: 5, y: 5 }, v: 1,
    });
    room.receiveLive(batch("ann:a1", "aaaaaaaaaaaaaaaa"));
    room.receiveLive(batch("eve:e1", "bbbbbbbbbbbbbbbb"));
    to(100);
    room.ghosts.tick();
    expect(room.ghosts.strokes().map((stroke) => stroke.id)).toEqual(["aaaaaaaaaaaaaaaa"]);
    expect(room.visibleCursors().map((cursor) => cursor.userId)).toEqual(["ann"]);
    expect(room.viewOf("ann")).toBeNull();
    room.merged(["aaaaaaaaaaaaaaaa"]);
    expect(room.ghosts.strokes()).toEqual([]);
  });
});

describe("the engine's soft lock (§6.2)", () => {
  const board: Board = {
    images: [],
    strokes: [],
    texts: [{ color: "#ffffff", fontSize: 20, height: 40, id: "t1", text: "hello", width: 200, x: 0, y: 0 }],
    version: 1,
  };

  it("refuses to open a locked box with the toast, and still lets it be deleted", () => {
    const engine = new BoardEngine(board);
    engine.textLock = (id) => (id === "t1" ? "Cid is typing in this box." : null);
    engine.setEditingText("t1");
    expect(engine.state.editingTextId).toBeNull();
    expect(engine.state.notice).toBe("Cid is typing in this box.");
    engine.commit({ ...engine.board, texts: [] });
    expect(engine.board.texts).toEqual([]);
    engine.dispose();
  });

  it("keeps what this person is typing over a remote record that won", () => {
    const engine = new BoardEngine(board);
    engine.setEditingText("t1");
    const box = engine.board.texts[0];
    engine.changeLive({ ...engine.board, texts: [{ ...box, text: "hello world" }] }, "text:t1");
    engine.applyRemote((current) => ({ ...current, texts: current.texts.map((t) => ({ ...t, text: "theirs", x: 50 })) }));
    expect(engine.board.texts[0].text).toBe("hello world");
    expect(engine.board.texts[0].x).toBe(50);
    engine.dispose();
  });
});
