// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { DEFAULT_TUNING, DeviceSends, type BoardChannel, type ChannelState, type Clock, type PresenceState, type RealtimeTuning } from "../sync/realtime";
import { LivePresence } from "./livePresence";
import { LiveTeaching } from "./liveTeaching";

function manualClock() {
  let now = 1000;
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
  return { clock, now: () => now, to };
}

function fakeChannel(state: ChannelState = "joined") {
  const sent: { event: string; payload: Record<string, unknown> }[] = [];
  const tracked: PresenceState[] = [];
  const channel = {
    leave: () => {},
    peers: () => [],
    refreshToken: () => {},
    send: (event: string, payload: object) => sent.push({ event, payload: payload as Record<string, unknown> }),
    state,
    track: (presence: PresenceState) => tracked.push(presence),
  } as BoardChannel & { state: ChannelState };
  return { channel, sent, tracked };
}

const presence = (userId: string, deviceId: string, role: PresenceState["role"], since: number, following: string | null = null): PresenceState => ({
  colourIndex: 1,
  device: "web",
  deviceId,
  displayName: `Fake ${userId}`,
  editingTextId: null,
  following,
  role,
  since,
  tool: "draw",
  userId,
  v: 1,
});

const people = [
  { colour: 5, display_name: "Olivia", role: "owner", status: "member", user_id: "olivia" },
  { colour: 2, display_name: "Eddie", role: "editor", status: "member", user_id: "eddie" },
  { colour: 3, display_name: "Vera", role: "viewer", status: "member", user_id: "vera" },
];

async function make(self: { role: PresenceState["role"]; userId: string }, tuning: Partial<RealtimeTuning> = {}) {
  const { clock, now, to } = manualClock();
  const main = fakeChannel();
  const audience = fakeChannel();
  const tune = { ...DEFAULT_TUNING, ...tuning };
  const sends = new DeviceSends((event, payload) => (event === "react" ? audience.channel.send(event, payload) : main.channel.send(event, payload)), tune, clock);
  const room = new LivePresence({
    boardId: "b",
    canBroadcast: () => self.role !== "viewer",
    channel: main.channel,
    clock,
    joined: () => main.channel.state === "joined",
    maxLiveEditors: () => 10,
    nodePeople: () => Promise.resolve(people as never),
    onChange: () => {},
    own: presence(self.userId, "d1", self.role, 500),
    sends,
    tuning: () => tune,
    visible: () => true,
  });
  const teaching = new LiveTeaching({
    canBroadcast: () => self.role !== "viewer",
    clock,
    joined: () => main.channel.state === "joined",
    onChange: () => {},
    room,
    sends,
    tuning: () => tune,
    visible: () => true,
  });
  teaching.setAudience(audience.channel);
  await Promise.resolve();
  await Promise.resolve();
  const peers = (list: PresenceState[]) => {
    room.setPeers(list);
    teaching.presenceChanged();
    teaching.gate();
  };
  return { audience, clock, main, now, peers, room, teaching, to, tune };
}

const view = { h: 800, w: 1200, x: 10, y: 20 };

describe("LiveTeaching: follow (§7.1)", () => {
  it("follows a person's leading device, tracks `following`, and moves to each new view of that key", async () => {
    const { main, peers, room, teaching, to } = await make({ role: "viewer", userId: "vera" });
    peers([presence("olivia", "o1", "owner", 100), presence("olivia", "o2", "owner", 50)]);
    room.receiveCursor({ key: "olivia:o1", tip: null, v: 1, view, x: null, y: null });
    expect(teaching.follow("olivia")).toBe(true);
    expect(teaching.following).toBe("olivia:o1");
    expect(teaching.target?.view).toEqual(view);
    to(5000);
    expect(main.tracked.at(-1)?.following).toBe("olivia:o1");
    const seq = teaching.target!.seq;
    room.receiveCursor({ key: "olivia:o2", tip: null, v: 1, view: { ...view, x: 99 }, x: null, y: null });
    expect(teaching.target!.seq).toBe(seq);
    room.receiveCursor({ key: "olivia:o1", tip: null, v: 1, view: { ...view, x: 50 }, x: null, y: null });
    expect(teaching.target).toEqual({ seq: seq + 1, view: { ...view, x: 50 } });
  });

  it("cannot follow a viewer; panning stops following; the leader leaving shows a toast with the name", async () => {
    const { peers, teaching } = await make({ role: "editor", userId: "eddie" });
    peers([presence("olivia", "o1", "owner", 100), presence("vera", "v1", "viewer", 100)]);
    expect(teaching.follow("vera")).toBe(false);
    expect(teaching.follow("olivia")).toBe(true);
    teaching.stop("pan");
    expect(teaching.following).toBeNull();
    teaching.follow("olivia");
    peers([presence("vera", "v1", "viewer", 100)]);
    expect(teaching.following).toBeNull();
    expect(teaching.toast).toMatchObject({ kind: "left", name: "Olivia" });
  });

  it("leads while a trusted entry follows this device: the chip count and the cursor gate", async () => {
    const { main, peers, room, teaching, to } = await make({ role: "owner", userId: "olivia" });
    peers([presence("vera", "v1", "viewer", 100, "olivia:d1"), presence("eddie", "e1", "editor", 100, "olivia:d1")]);
    expect(teaching.followers).toBe(2);
    // A leader sends its view at once even with the pointer never over the board.
    room.camera(view);
    to(3000);
    expect(main.sent.filter((m) => m.event === "cursor").map((m) => m.payload.view)).toContainEqual(view);
    peers([presence("vera", "v1", "viewer", 100), presence("eddie", "e1", "editor", 100)]);
    expect(teaching.followers).toBe(0);
  });

  it("stops following when teaching is switched off", async () => {
    const { peers, teaching, tune } = await make({ role: "viewer", userId: "vera" });
    peers([presence("olivia", "o1", "owner", 100)]);
    teaching.follow("olivia");
    tune.teaching_enabled = false;
    teaching.gate();
    expect(teaching.following).toBeNull();
    expect(teaching.on).toBe(false);
  });
});

describe("LiveTeaching: Bring everyone here (§7.2)", () => {
  it("sends a rounded view; a receiver follows the summoner and moves to that view", async () => {
    const a = await make({ role: "owner", userId: "olivia" });
    a.peers([presence("vera", "v1", "viewer", 100)]);
    expect(a.teaching.summon({ h: 800.00049, w: 1200, x: -1.23456, y: 2 })).toBe(true);
    const summon = a.main.sent.find((m) => m.event === "summon")!;
    expect(summon.payload).toEqual({ key: "olivia:d1", v: 1, view: { h: 800, w: 1200, x: -1.235, y: 2 } });
    expect(a.teaching.toast).toMatchObject({ kind: "summoning" });

    const b = await make({ role: "viewer", userId: "vera" });
    b.peers([presence("olivia", "d1", "owner", 100)]);
    b.teaching.receive("summon", summon.payload);
    expect(b.teaching.following).toBe("olivia:d1");
    expect(b.teaching.target?.view).toEqual(summon.payload.view);
    expect(b.teaching.toast).toMatchObject({ kind: "summoned", name: "Olivia" });
  });

  it("ignores a summon from a viewer or from someone not in presence; a viewer cannot summon", async () => {
    const b = await make({ role: "editor", userId: "eddie" });
    b.peers([presence("vera", "v1", "viewer", 100)]);
    b.teaching.receive("summon", { key: "vera:v1", v: 1, view });
    b.teaching.receive("summon", { key: "olivia:o9", v: 1, view });
    expect(b.teaching.following).toBeNull();
    const v = await make({ role: "viewer", userId: "vera" });
    v.peers([presence("olivia", "o1", "owner", 100)]);
    expect(v.teaching.summon(view)).toBe(false);
  });
});

describe("LiveTeaching: Laser and ping (§7.3, §7.4)", () => {
  const sample = (at: number, x: number) => ({ at, board: { x, y: 0 }, screen: { x, y: 0 } });

  it("a moved press draws at once and streams `laser` batches; the cursor waits meanwhile", async () => {
    const { main, now, peers, teaching, to } = await make({ role: "editor", userId: "eddie" });
    peers([presence("vera", "v1", "viewer", 100)]);
    teaching.laserDown(sample(now(), 0));
    to(now() + 10);
    teaching.laserMove(sample(now(), 20));
    expect(teaching.trails.frame().length).toBe(1);
    to(now() + 200);
    teaching.laserMove(sample(now(), 40));
    teaching.laserUp();
    to(now() + 1000);
    const lasers = main.sent.filter((m) => m.event === "laser");
    expect(lasers.length).toBeGreaterThanOrEqual(1);
    expect(lasers.at(-1)!.payload.end).toBe("commit");
    expect(lasers[0].payload.t0).toBeTypeOf("number");
  });

  it("a press held still pings: drawn here at once and sent", async () => {
    const { main, now, peers, teaching, to } = await make({ role: "owner", userId: "olivia" });
    peers([presence("vera", "v1", "viewer", 100)]);
    teaching.laserDown({ at: now(), board: { x: 12.3456, y: 7 }, screen: { x: 0, y: 0 } });
    to(now() + DEFAULT_TUNING.PING_HOLD_MS);
    expect(main.sent.find((m) => m.event === "ping")?.payload).toEqual({ key: "olivia:d1", v: 1, x: 12.346, y: 7 });
    expect(teaching.pings).toHaveLength(1);
    to(now() + DEFAULT_TUNING.PING_MS + 10);
    expect(teaching.pings).toHaveLength(0);
  });

  it("a viewer's Laser does nothing; trails from trusted keys play back and move the sender's arrow", async () => {
    const { main, now, peers, room, teaching, to } = await make({ role: "viewer", userId: "vera" });
    peers([presence("olivia", "o1", "owner", 100)]);
    teaching.laserDown(sample(now(), 0));
    to(now() + 1000);
    expect(main.sent.filter((m) => m.event === "ping" || m.event === "laser")).toEqual([]);
    teaching.receive("laser", { end: "commit", id: "0123456789abcdef", key: "olivia:o1", n: 0, points: [[1, 2, 0], [3, 4, 16]], t0: 5, v: 1 });
    teaching.receive("laser", { end: "commit", id: "fedcba9876543210", key: "olivia:o9", n: 0, points: [[1, 2, 0]], t0: 5, v: 1 });
    to(now() + 500);
    expect(teaching.trails.frame().map((t) => t.id)).toEqual(["0123456789abcdef"]);
    expect(room.allCursors().find((c) => c.key === "olivia:o1")?.message).toMatchObject({ x: 3, y: 4 });
  });
});

describe("LiveTeaching: reactions (§7.5)", () => {
  it("sends on the audience topic at most once per REACTION_MIN_MS, and shows its own bubble for REACTION_MS", async () => {
    const { audience, main, now, peers, teaching, to } = await make({ role: "viewer", userId: "vera" });
    peers([presence("olivia", "o1", "owner", 100)]);
    expect(teaching.canReact).toBe(true);
    expect(teaching.react("thumbs")).toBe(true);
    expect(teaching.react("party")).toBe(false);
    expect(audience.sent).toEqual([{ event: "react", payload: { key: "vera:d1", r: "thumbs", v: 1 } }]);
    expect(main.sent.filter((m) => m.event === "react")).toEqual([]);
    expect(teaching.ownReaction?.r).toBe("thumbs");
    to(now() + DEFAULT_TUNING.REACTION_MIN_MS);
    expect(teaching.react("party")).toBe(true);
    to(now() + DEFAULT_TUNING.REACTION_MS);
    expect(teaching.ownReaction).toBeNull();
  });

  it("shows a trusted sender's reaction on their avatar; a newer one replaces it; strangers and bad `r` are ignored", async () => {
    const { now, peers, teaching, to } = await make({ role: "owner", userId: "olivia" });
    peers([presence("vera", "v1", "viewer", 100)]);
    teaching.receiveAudience("react", { key: "vera:v1", r: "hand", v: 1 });
    expect(teaching.bubbles.get("vera")?.r).toBe("hand");
    expect(teaching.announcement).toMatchObject({ name: "Vera", r: "hand" });
    to(now() + 2000);
    teaching.receiveAudience("react", { key: "vera:v1", r: "question", v: 1 });
    to(now() + 2000);
    expect(teaching.bubbles.get("vera")?.r).toBe("question");
    to(now() + 1001);
    expect(teaching.bubbles.has("vera")).toBe(false);
    teaching.receiveAudience("react", { key: "sam:s1", r: "hand", v: 1 });
    teaching.receiveAudience("react", { key: "vera:v1", r: "boo", v: 1 });
    expect(teaching.bubbles.size).toBe(0);
  });
});
