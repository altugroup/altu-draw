// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** The teaching tools and comment pins (spec/collaboration.md §7). */

const ANN = "0b7c4f8e-0000-4000-8000-000000000001";
const BOB = "f00dcafe-1234-4abc-9def-0123456789ab";
const A = "00000000000000a1";
const B = "00000000000000b2";
const C = "00000000000000c3";
const ROOT = "c0000000000000a1";
const R1 = "c0000000000000b1";
const R2 = "c0000000000000b2";
const R3 = "c0000000000000b3";
const ROOT2 = "c0000000000000a2";

const stamps = (c: number, oc: number, op: string, p: string) => ({ c, oc, op, p });
const root = (id: string, s: ReturnType<typeof stamps>, patch: Record<string, unknown> = {}) => ({
  d: { anchor: { x: 100, y: 40 }, at: 1000, author: ANN, edited: false, id, resolved: false, root: null, text: "What is this?", ...patch },
  id,
  k: "comment",
  ...s,
});
const reply = (id: string, rootId: string, s: ReturnType<typeof stamps>, patch: Record<string, unknown> = {}) => ({
  d: { anchor: null, at: 2000, author: BOB, edited: false, id, resolved: false, root: rootId, text: "A reply", ...patch },
  id,
  k: "comment",
  ...s,
});
const stroke = (id: string, s: ReturnType<typeof stamps>) => ({
  d: { brush: "pen", color: "#ffffff", geometry: { kind: "freehand", points: [{ x: 1, y: 2 }] }, id, opacity: 1, precision: 3, width: 1.5 },
  id,
  k: "stroke",
  ...s,
});
const tomb = (id: string, c: number, p: string) => ({ c, id, p });
const set = (records: object[], tombstones: object[] = []) => ({ records, tombstones });
const BASE = set([root(ROOT, stamps(3, 3, A, A)), stroke("1111111111111111", stamps(1, 1, A, A))]);

const owner = (key: string, userId: string) => ({ key, role: "owner", userId });
const editor = (key: string, userId: string) => ({ key, role: "editor", userId });
const viewer = (key: string, userId: string) => ({ key, role: "viewer", userId });
const ROOM = [owner("ann:a1", "ann"), editor("bob:b1", "bob"), viewer("vic:v1", "vic")];

const press = (at: number, x: number, y: number, kind: "down" | "move" = "move") => ({ at, board: { x: x / 2, y: y / 2 }, kind, screen: { x, y } });
const laser = (n: number, points: number[][], end: false | "commit" = false, extra: Record<string, unknown> = {}) => ({
  end,
  id: "1a5e000000000001",
  key: "bob:b1",
  n,
  points,
  v: 1,
  ...(n === 0 ? { t0: 5000 } : {}),
  ...extra,
});
const pt = (t: number, x: number, y = 0) => ({ t, x, y });

export const TEACHING_GROUPS: Group[] = [
  // ── Follow (§7.1, §7.2) ──────────────────────────────────────────────
  {
    fn: "presence.followState",
    cases: [
      {
        name: "follow an editor, stop on a pan",
        input: { selfKey: "vic:v1", steps: [{ entries: ROOM, kind: "presence" }, { key: "bob:b1", kind: "follow" }, { kind: "pan" }] },
      },
      {
        name: "a viewer cannot be followed, nor this device, nor a key not present",
        input: { selfKey: "bob:b1", steps: [{ entries: ROOM, kind: "presence" }, { key: "vic:v1", kind: "follow" }, { key: "bob:b1", kind: "follow" }, { key: "zed:z1", kind: "follow" }] },
      },
      {
        name: "zoom, press and Stop each end it",
        input: {
          selfKey: "vic:v1",
          steps: [
            { entries: ROOM, kind: "presence" },
            { key: "ann:a1", kind: "follow" },
            { kind: "zoom" },
            { key: "ann:a1", kind: "follow" },
            { kind: "press" },
            { key: "ann:a1", kind: "follow" },
            { kind: "stop" },
          ],
        },
      },
      {
        name: "the leader leaves: the toast says so",
        input: { selfKey: "vic:v1", steps: [{ entries: ROOM, kind: "presence" }, { key: "bob:b1", kind: "follow" }, { entries: [ROOM[0], ROOM[2]], kind: "presence" }] },
      },
      {
        name: "the leader becomes a viewer: it ends without a toast",
        input: { selfKey: "vic:v1", steps: [{ entries: ROOM, kind: "presence" }, { key: "bob:b1", kind: "follow" }, { entries: [ROOM[0], viewer("bob:b1", "bob"), ROOM[2]], kind: "presence" }] },
      },
      {
        name: "a summon switches leader and says who brought everyone",
        input: { selfKey: "vic:v1", steps: [{ entries: ROOM, kind: "presence" }, { key: "bob:b1", kind: "follow" }, { key: "ann:a1", kind: "summon" }] },
      },
      {
        name: "a summon from a viewer or an unknown key is ignored",
        input: { selfKey: "bob:b1", steps: [{ entries: ROOM, kind: "presence" }, { key: "vic:v1", kind: "summon" }, { key: "zed:z1", kind: "summon" }] },
      },
      {
        name: "leaving the channel or teaching off ends it; nothing starts while either is off",
        input: {
          selfKey: "vic:v1",
          steps: [
            { entries: ROOM, kind: "presence" },
            { key: "bob:b1", kind: "follow" },
            { joined: false, kind: "channel" },
            { key: "bob:b1", kind: "follow" },
            { joined: true, kind: "channel" },
            { key: "bob:b1", kind: "follow" },
            { kind: "teaching", on: false },
            { key: "bob:b1", kind: "summon" },
            { kind: "teaching", on: true },
            { key: "bob:b1", kind: "summon" },
          ],
        },
      },
      {
        name: "the leader's other device staying does not keep a follow of the device that left",
        input: {
          selfKey: "vic:v1",
          steps: [
            { entries: [...ROOM, editor("bob:b2", "bob")], kind: "presence" },
            { key: "bob:b2", kind: "follow" },
            { entries: ROOM, kind: "presence" },
          ],
        },
      },
    ],
  },
  {
    fn: "presence.followEase",
    cases: [
      {
        name: "linear over 500 ms",
        input: { duration: 500, from: { x: 0, y: 0, zoom: 1 }, samples: [0, 100, 250, 499, 500, 900], start: 0, to: { x: 100, y: -50, zoom: 0.5 } },
      },
      { name: "reduced motion: at once", input: { duration: 0, from: { x: 0, y: 0, zoom: 1 }, samples: [0, 1], start: 0, to: { x: 10, y: 20, zoom: 2 } } },
      { name: "before the start: where it was", input: { duration: 500, from: { x: 5, y: 5, zoom: 1 }, samples: [900, 1000, 1250], start: 1000, to: { x: 25, y: 5, zoom: 3 } } },
    ],
  },
  {
    fn: "presence.leadingDevice",
    cases: [
      {
        name: "the device whose view came last",
        input: {
          entries: [
            { key: "bob:b1", since: 100, userId: "bob" },
            { key: "bob:b2", since: 200, userId: "bob" },
          ],
          userId: "bob",
          viewAt: { "bob:b1": 500, "bob:b2": 900 },
        },
      },
      {
        name: "no view yet: the earliest since",
        input: {
          entries: [
            { key: "bob:b2", since: 200, userId: "bob" },
            { key: "bob:b1", since: 300, userId: "bob" },
          ],
          userId: "bob",
          viewAt: {},
        },
      },
      {
        name: "ties go by key",
        input: {
          entries: [
            { key: "bob:b2", since: 100, userId: "bob" },
            { key: "bob:b1", since: 100, userId: "bob" },
          ],
          userId: "bob",
          viewAt: { "bob:b1": 400, "bob:b2": 400 },
        },
      },
      { name: "the person is not there", input: { entries: [{ key: "ann:a1", since: 1, userId: "ann" }], userId: "bob", viewAt: {} } },
    ],
  },
  // ── Laser and ping (§7.3, §7.4) ──────────────────────────────────────
  {
    fn: "presence.pingHold",
    cases: [
      {
        name: "a move past 4 px starts the trail with every sample so far",
        input: { steps: [press(1000, 100, 100, "down"), press(1050, 101, 101), press(1100, 106, 100), press(1150, 120, 100), { at: 1300, kind: "up" }], tuning: null, until: 3000 },
      },
      {
        name: "held still for 500 ms: a ping at the press point; the rest of the press draws nothing",
        input: { steps: [press(0, 200, 200, "down"), press(200, 202, 201), press(600, 300, 300), { at: 900, kind: "up" }], tuning: null, until: 2000 },
      },
      { name: "a tap: nothing", input: { steps: [press(0, 10, 10, "down"), { at: 120, kind: "up" }], tuning: null, until: 2000 } },
      {
        name: "a move at 499 ms starts the trail, no ping",
        input: { steps: [press(0, 10, 10, "down"), press(499, 30, 10), { at: 800, kind: "up" }], tuning: null, until: 2000 },
      },
      {
        name: "PING_HOLD_MS and the move threshold come from realtime_tuning",
        input: { steps: [press(0, 10, 10, "down"), press(100, 18, 10), press(300, 18, 10), { at: 400, kind: "up" }], tuning: { CURSOR_MIN_MOVE_PX: 10, PING_HOLD_MS: 250 }, until: 1000 },
      },
    ],
  },
  {
    fn: "realtime.laserBatches",
    cases: [
      {
        name: "batches on the 250 ms grid, then an end batch with the points not yet sent",
        input: {
          bucket: null,
          steps: [
            { at: 1000, id: "1a5e000000000001", kind: "start", points: [pt(0, 0), pt(40, 5)], t0: 960 },
            { at: 1100, kind: "point", point: pt(140, 10) },
            { at: 1300, kind: "point", point: pt(340, 20) },
            { at: 1310, kind: "end" },
          ],
          tuning: null,
          until: 3000,
        },
      },
      {
        name: "a trail shorter than one batch is still sent, as one batch with end commit",
        input: { bucket: null, steps: [{ at: 0, id: "1a5e000000000002", kind: "start", points: [pt(0, 1, 1), pt(30, 9, 1)], t0: 0 }, { at: 60, kind: "point", point: pt(60, 15, 2) }, { at: 90, kind: "end" }], tuning: null, until: 1000 },
      },
      {
        name: "the end batch is empty when everything went",
        input: { bucket: null, steps: [{ at: 0, id: "1a5e000000000003", kind: "start", points: [pt(0, 1), pt(20, 2)], t0: 0 }, { at: 400, kind: "end" }], tuning: null, until: 1000 },
      },
      {
        name: "at most LIVE_MAX_POINTS a batch; the end splits what is left",
        input: {
          bucket: null,
          steps: [
            { at: 0, id: "1a5e000000000004", kind: "start", points: [pt(0, 1), pt(1, 2), pt(2, 3), pt(3, 4), pt(4, 5)], t0: 0 },
            { at: 260, kind: "point", point: pt(260, 6) },
            { at: 270, kind: "point", point: pt(270, 7) },
            { at: 280, kind: "point", point: pt(280, 8) },
            { at: 290, kind: "end" },
          ],
          tuning: { LIVE_MAX_POINTS: 2 },
          until: 3000,
        },
      },
      {
        name: "no token at a batch: its points wait; the end waits for a token",
        input: {
          bucket: { burst: 1, rate: 2 },
          steps: [
            { at: 0, id: "1a5e000000000005", kind: "start", points: [pt(0, 1)], t0: 0 },
            { at: 100, count: 1, kind: "spend" },
            { at: 300, kind: "point", point: pt(300, 2) },
            { at: 600, kind: "end" },
          ],
          tuning: null,
          until: 3000,
        },
      },
      {
        name: "gate closed: nothing, not even the end",
        input: { bucket: null, steps: [{ at: 0, kind: "gate", open: false }, { at: 0, id: "1a5e000000000006", kind: "start", points: [pt(0, 1), pt(50, 2)], t0: 0 }, { at: 300, kind: "end" }], tuning: null, until: 1000 },
      },
    ],
  },
  {
    fn: "presence.laserFade",
    cases: [
      {
        name: "points play 50 ms after their time and fade over 1.5 s; the trail goes when faded",
        input: {
          events: [
            { at: 1000, kind: "laser", message: laser(0, [[0, 0, 0], [10, 0, 100]]) },
            { at: 1040, kind: "frame" },
            { at: 1050, kind: "frame" },
            { at: 1150, kind: "frame" },
            { at: 1250, kind: "laser", message: laser(1, [[20, 0, 250]], "commit") },
            { at: 1800, kind: "frame" },
            { at: 2550, kind: "frame" },
            { at: 2799, kind: "frame" },
            { at: 2800, kind: "frame" },
          ],
          tuning: null,
        },
      },
      {
        name: "a trail first seen at a later batch plays its first point at arrival + lag",
        input: { events: [{ at: 500, kind: "laser", message: laser(2, [[5, 5, 600], [6, 6, 700]]) }, { at: 550, kind: "frame" }, { at: 650, kind: "frame" }], tuning: null },
      },
      {
        name: "duplicate and older batches and another key's batch are ignored",
        input: {
          events: [
            { at: 0, kind: "laser", message: laser(0, [[0, 0, 0]]) },
            { at: 10, kind: "laser", message: laser(0, [[99, 99, 5]]) },
            { at: 20, kind: "laser", message: laser(1, [[1, 1, 20]], false, { key: "eve:e1" }) },
            { at: 100, kind: "frame" },
          ],
          tuning: null,
        },
      },
      {
        name: "this device's own trail: drawn at once, the same fade",
        input: {
          events: [
            { at: 0, id: "1a5e0000000000ff", kind: "own", x: 1, y: 1 },
            { at: 300, id: "1a5e0000000000ff", kind: "own", x: 2, y: 2 },
            { at: 300, kind: "frame" },
            { at: 1500, kind: "frame" },
            { at: 1800, kind: "frame" },
          ],
          tuning: null,
        },
      },
      {
        name: "LASER_FADE_MS from realtime_tuning",
        input: { events: [{ at: 0, kind: "laser", message: laser(0, [[0, 0, 0]]) }, { at: 150, kind: "frame" }, { at: 300, kind: "frame" }], tuning: { LASER_FADE_MS: 200 } },
      },
    ],
  },
  // ── The audience topic (§7.5) ────────────────────────────────────────
  {
    fn: "share.audienceTopic",
    cases: [
      { name: "lower-cased, :audience", input: { boardId: "3F2E8B1C-0D4A-4E5F-9A6B-7C8D9E0F1A2B", epoch: 7 } },
      { name: "epoch zero", input: { boardId: "3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b", epoch: 0 } },
    ],
  },
  {
    fn: "share.parseAudienceTopic",
    cases: [
      { name: "well formed", input: { topic: "board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7:audience" } },
      { name: "a main topic is not an audience topic", input: { topic: "board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7" } },
      { name: "a leading zero in the epoch", input: { topic: "board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:07:audience" } },
      { name: "upper case", input: { topic: "board:3F2E8B1C-0D4A-4E5F-9A6B-7C8D9E0F1A2B:7:audience" } },
      { name: "another suffix", input: { topic: "board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7:audiences" } },
      { name: "no epoch", input: { topic: "board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:audience" } },
    ],
  },
  // ── Comment pins (§7.6) ──────────────────────────────────────────────
  {
    fn: "comments.threads",
    cases: [
      {
        name: "two replies written at once both survive in every order",
        input: { device: C, patches: [set([reply(R1, ROOT, stamps(5, 5, A, A), { author: ANN, text: "from Ann" })]), set([reply(R2, ROOT, stamps(5, 5, B, B), { text: "from Bob" })])], snapshot: BASE },
      },
      {
        name: "three authors, replies by time then creation stamp; a stroke is not a comment",
        input: {
          device: C,
          patches: [
            set([reply(R1, ROOT, stamps(4, 4, A, A), { at: 3000 })]),
            set([reply(R2, ROOT, stamps(4, 4, B, B), { at: 1500 })]),
            set([reply(R3, ROOT, stamps(9, 9, C, C), { at: 1500, author: "" })]),
          ],
          snapshot: BASE,
        },
      },
      {
        name: "a reply racing the thread's deletion is an orphan: not shown",
        input: {
          device: C,
          patches: [set([], [tomb(ROOT, 7, A), tomb(R1, 8, A)]), set([reply(R2, ROOT, stamps(6, 6, B, B), { text: "late" })])],
          snapshot: set([root(ROOT, stamps(3, 3, A, A)), reply(R1, ROOT, stamps(4, 4, A, A))]),
        },
      },
      {
        name: "a resolve racing a reply: both kept",
        input: {
          device: C,
          patches: [set([root(ROOT, stamps(6, 3, A, B), { resolved: true })]), set([reply(R1, ROOT, stamps(6, 6, A, A))])],
          snapshot: BASE,
        },
      },
      {
        name: "a resolve and an edit of the root at once: the later write wins",
        input: {
          device: C,
          patches: [set([root(ROOT, stamps(6, 3, A, B), { resolved: true })]), set([root(ROOT, stamps(7, 3, A, A), { edited: true, text: "What is this, exactly?" })])],
          snapshot: BASE,
        },
      },
      {
        name: "an edited reply; threads by the root's time; a reply naming a reply is an orphan",
        input: {
          device: C,
          patches: [
            set([root(ROOT2, stamps(4, 4, B, B), { anchor: { x: -5, y: 9.5 }, at: 500, author: BOB, text: "Earlier pin" })]),
            set([reply(R1, ROOT, stamps(8, 5, A, A), { edited: true, text: "A reply, edited" })]),
            set([reply(R2, R1, stamps(6, 6, B, B), { text: "reply to a reply" })]),
          ],
          snapshot: BASE,
        },
      },
      {
        name: "a deleted reply is gone; the thread stays",
        input: { device: C, patches: [set([], [tomb(R1, 9, B)])], snapshot: set([root(ROOT, stamps(3, 3, A, A)), reply(R1, ROOT, stamps(4, 4, B, B))]) },
      },
      { name: "no comments", input: { device: C, patches: [], snapshot: set([stroke("1111111111111111", stamps(1, 1, A, A))]) } },
    ],
  },
  {
    fn: "comments.canAct",
    cases: [
      ...(["add", "reply", "resolve"] as const).flatMap((action) => [
        { name: `${action}: an editor may`, input: { action, author: BOB, owner: false, self: ANN, shared: true, writable: true } },
        { name: `${action}: not on a read-only board`, input: { action, author: BOB, owner: true, self: ANN, shared: true, writable: false } },
      ]),
      { name: "edit: one's own comment", input: { action: "edit", author: ANN, owner: false, self: ANN, shared: true, writable: true } },
      { name: "edit: not someone else's, even as the owner", input: { action: "edit", author: BOB, owner: true, self: ANN, shared: true, writable: true } },
      { name: "edit: no author on an unshared board counts as one's own", input: { action: "edit", author: "", owner: true, self: ANN, shared: false, writable: true } },
      { name: "edit: no author on a shared board is no one's", input: { action: "edit", author: "", owner: true, self: ANN, shared: true, writable: true } },
      { name: "edit: signed out, no author, unshared", input: { action: "edit", author: "", owner: true, self: null, shared: false, writable: true } },
      { name: "delete: one's own", input: { action: "delete", author: ANN, owner: false, self: ANN, shared: true, writable: true } },
      { name: "delete: the owner deletes anyone's", input: { action: "delete", author: BOB, owner: true, self: ANN, shared: true, writable: true } },
      { name: "delete: an editor cannot delete another's", input: { action: "delete", author: BOB, owner: false, self: ANN, shared: true, writable: true } },
      { name: "delete: nothing on a read-only board", input: { action: "delete", author: ANN, owner: true, self: ANN, shared: true, writable: false } },
    ],
  },
  {
    fn: "comments.validText",
    cases: [
      { name: "trimmed", input: { text: "  Hej!\n" } },
      { name: "line breaks inside are kept", input: { text: "rad ett\nrad två" } },
      { name: "white space only", input: { text: " \n\t " } },
      { name: "empty", input: { text: "" } },
      { name: "2000 characters", input: { text: "a".repeat(2000) } },
      { name: "2001 characters", input: { text: "a".repeat(2001) } },
      { name: "2000 emoji (scalar values, not UTF-16 units)", input: { text: "😀".repeat(2000) } },
      { name: "2001 emoji", input: { text: "😀".repeat(2001) } },
      { name: "trimming brings it within the limit", input: { text: ` ${"b".repeat(2000)}  ` } },
    ],
  },
  {
    fn: "comments.deleteThread",
    cases: [
      {
        name: "the root, then its live replies by id; other threads and tombstones left alone",
        input: {
          records: [
            reply(R3, ROOT, stamps(6, 6, A, A)),
            root(ROOT, stamps(3, 3, A, A)),
            reply(R1, ROOT, stamps(4, 4, B, B)),
            reply(R2, ROOT2, stamps(5, 5, B, B)),
            { c: 9, id: "c0000000000000b0", p: A, x: 1 },
            stroke("1111111111111111", stamps(1, 1, A, A)),
          ],
          root: ROOT,
        },
      },
      { name: "a root with no replies", input: { records: [root(ROOT, stamps(3, 3, A, A))], root: ROOT } },
    ],
  },
];
