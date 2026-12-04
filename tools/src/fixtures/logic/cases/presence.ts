// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** Presence and the people on a board (spec/collaboration.md §4.3, §4.6, §6.1, §6.2, §7.1). */

type Role = "owner" | "editor" | "viewer";
const entry = (userId: string, deviceId: string, role: Role, since: number, editingTextId: string | null = null) => ({
  deviceId,
  editingTextId,
  key: `${userId}:${deviceId}`,
  role,
  since,
  userId,
});

// Ann owns the board; Bob (two devices), Cid, Dan and Eve edit; Vic views.
const ROOM = [
  entry("bob", "b2", "editor", 300),
  entry("ann", "a1", "owner", 900),
  entry("cid", "c1", "editor", 100),
  entry("bob", "b1", "editor", 200),
  entry("vic", "v1", "viewer", 50),
  entry("dan", "d1", "editor", 400),
  entry("eve", "e1", "editor", 400),
];
const TEXT = "3f9c0a1b2c3d4e5f";

const VIEW = { h: 800, w: 1200, x: 0, y: 0 };
const gate = { canBroadcast: true, others: 1, room: 2, visible: true };
const at = (ms: number, x: number, y: number) => ({ at: ms, board: { x: x / 2, y: y / 2 }, kind: "pointer", screen: { x, y } });

export const PRESENCE_GROUPS: Group[] = [
  {
    fn: "presence.liveEditors",
    cases: [
      { name: "the owner first, then by earliest since; viewers never count", input: { entries: ROOM, max: 10, self: "dan" } },
      { name: "a person's earliest device counts", input: { entries: ROOM, max: 3, self: "bob" } },
      { name: "past the limit", input: { entries: ROOM, max: 3, self: "dan" } },
      { name: "a tie on since goes by presence key", input: { entries: ROOM, max: 4, self: "eve" } },
      { name: "the owner is never past the limit", input: { entries: ROOM, max: 1, self: "ann" } },
      { name: "a viewer is never past the limit", input: { entries: ROOM, max: 1, self: "vic" } },
      { name: "without the owner present the editors fill the places", input: { entries: ROOM.filter((e) => e.userId !== "ann"), max: 2, self: "bob" } },
      { name: "alone", input: { entries: [entry("dan", "d1", "editor", 400)], max: 10, self: "dan" } },
    ],
  },
  {
    fn: "presence.softLock",
    cases: [
      { name: "free", input: { entries: ROOM, selfKey: "dan:d1", textId: TEXT } },
      { name: "another person types in it", input: { entries: [...ROOM, entry("cid", "c1", "editor", 100, TEXT)], selfKey: "dan:d1", textId: TEXT } },
      { name: "this person on another device", input: { entries: [entry("bob", "b1", "editor", 200, TEXT), entry("bob", "b2", "editor", 300)], selfKey: "bob:b2", textId: TEXT } },
      { name: "this device's own entry does not lock", input: { entries: [entry("dan", "d1", "editor", 400, TEXT)], selfKey: "dan:d1", textId: TEXT } },
      {
        name: "two holders: the earliest since",
        input: { entries: [entry("eve", "e1", "editor", 500, TEXT), entry("cid", "c1", "editor", 100, TEXT)], selfKey: "dan:d1", textId: TEXT },
      },
      { name: "another box", input: { entries: [entry("cid", "c1", "editor", 100, "0000000000000001")], selfKey: "dan:d1", textId: TEXT } },
    ],
  },
  {
    fn: "presence.avatarStack",
    cases: [
      { name: "the owner first, then by since; this person left out", input: { entries: ROOM.slice(0, 5), self: "cid" } },
      { name: "at most five, then +n", input: { entries: [...ROOM, entry("fay", "f1", "viewer", 10), entry("gus", "g1", "editor", 20)], self: "ann" } },
      { name: "only this person", input: { entries: [entry("ann", "a1", "owner", 1), entry("ann", "a2", "owner", 2)], self: "ann" } },
    ],
  },
  {
    fn: "presence.trackThrottle",
    cases: [
      {
        name: "the first change goes at once, later ones fold at the 2 s mark",
        input: {
          changes: [
            { at: 0, presence: { editingTextId: null, tool: "draw" } },
            { at: 3000, presence: { editingTextId: null, tool: "text" } },
            { at: 3500, presence: { editingTextId: "a", tool: "text" } },
            { at: 4000, presence: { editingTextId: "b", tool: "text" } },
          ],
          minMs: 2000,
          until: 10_000,
        },
      },
      {
        name: "a change soon after the join waits for the mark",
        input: { changes: [{ at: 0, presence: { tool: "draw" } }, { at: 500, presence: { tool: "select" } }], minMs: 2000, until: 5000 },
      },
      {
        name: "nothing when back to what was tracked by the mark",
        input: {
          changes: [
            { at: 0, presence: { tool: "draw" } },
            { at: 2500, presence: { tool: "text" } },
            { at: 3000, presence: { tool: "select" } },
            { at: 3500, presence: { tool: "text" } },
          ],
          minMs: 2000,
          until: 8000,
        },
      },
      { name: "an unchanged entry is not tracked", input: { changes: [{ at: 0, presence: { tool: "draw" } }, { at: 5000, presence: { tool: "draw" } }], minMs: 2000, until: 8000 } },
    ],
  },
  {
    fn: "presence.cursorShown",
    cases: [
      { name: "fresh", input: { idleMs: 1000, inPresence: true, lastAt: 0, now: 300, x: 10 } },
      { name: "just before idle + 4 s", input: { idleMs: 1000, inPresence: true, lastAt: 0, now: 4999, x: 10 } },
      { name: "at idle + 4 s it is gone", input: { idleMs: 1000, inPresence: true, lastAt: 0, now: 5000, x: 10 } },
      { name: "off the board", input: { idleMs: 1000, inPresence: true, lastAt: 0, now: 100, x: null } },
      { name: "left presence", input: { idleMs: 1000, inPresence: false, lastAt: 0, now: 100, x: 10 } },
    ],
  },
  {
    fn: "presence.outlineShown",
    cases: [
      { name: "a smaller view inside this one", input: { mine: VIEW, view: { h: 400, w: 600, x: 100, y: 100 } } },
      { name: "partly visible", input: { mine: VIEW, view: { h: 400, w: 600, x: 1000, y: 700 } } },
      { name: "touching an edge only is not visible", input: { mine: VIEW, view: { h: 400, w: 600, x: 1200, y: 0 } } },
      { name: "outside", input: { mine: VIEW, view: { h: 400, w: 600, x: 5000, y: 5000 } } },
      { name: "90 % wide is too big", input: { mine: VIEW, view: { h: 400, w: 1080, x: 0, y: 0 } } },
      { name: "a larger view adds nothing", input: { mine: VIEW, view: { h: 2000, w: 3000, x: -500, y: -500 } } },
    ],
  },
  {
    fn: "presence.overviewCamera",
    cases: [
      { name: "content and two views", input: { content: { maxX: 900, maxY: 500, minX: 100, minY: 100 }, views: [{ h: 800, w: 1200, x: -200, y: 0 }, { h: 300, w: 400, x: 2000, y: 1500 }] } },
      { name: "only views", input: { content: null, views: [{ h: 1024, w: 1366, x: 0, y: 0 }] } },
      { name: "nothing to show", input: { content: null, views: [] } },
    ],
  },
  {
    fn: "presence.followCamera",
    cases: [
      { name: "the spec's example", input: { height: 500, view: { h: 800, w: 1000, x: 0, y: 0 }, width: 500 } },
      { name: "a wide view in a tall viewport", input: { height: 1024, view: { h: 100, w: 2000, x: -500, y: 40 }, width: 768 } },
      { name: "a rect thinner than one unit", input: { height: 600, view: { h: 0.2, w: 0.5, x: 10, y: 10 }, width: 800 } },
      { name: "a huge view clamps to the smallest zoom", input: { height: 600, view: { h: 1e9, w: 1e9, x: 0, y: 0 }, width: 800 } },
    ],
  },
  {
    fn: "realtime.cursorThrottle",
    cases: [
      {
        name: "while a stroke streams as live, no cursor; the next move after it goes",
        input: {
          gate,
          steps: [
            { at: 0, kind: "camera", view: VIEW },
            at(0, 100, 100),
            { at: 100, kind: "gate", ...gate, drawing: true },
            at(600, 200, 100),
            at(1100, 300, 100),
            { at: 1300, kind: "gate", ...gate, drawing: false },
            at(1400, 310, 100),
          ],
          tuning: null,
          until: 3000,
        },
      },
      {
        name: "leading in a lecture: past CURSOR_ROOM_MAX, every camera change goes, the pointer never on the board",
        input: {
          gate: { ...gate, leading: true, others: 30, room: 31 },
          steps: [
            { at: 0, kind: "camera", view: VIEW },
            { at: 100, kind: "camera", view: { ...VIEW, x: 50 } },
            { at: 300, kind: "camera", view: { ...VIEW, x: 120 } },
            { at: 2000, kind: "camera", view: { ...VIEW, x: 120, w: 600, h: 400 } },
          ],
          tuning: null,
          until: 4000,
        },
      },
      {
        name: "a first follower: the view goes at once even with the pointer idle; in a big room only while leading",
        input: {
          gate: { ...gate, others: 20, room: 21 },
          steps: [
            { at: 0, kind: "camera", view: VIEW },
            at(0, 100, 100),
            { at: 1500, kind: "gate", ...gate, leading: true, others: 20, room: 21 },
            { at: 1700, kind: "camera", view: { ...VIEW, y: 30 } },
            { at: 2500, kind: "gate", ...gate, leading: false, others: 20, room: 21 },
            { at: 2600, kind: "camera", view: { ...VIEW, y: 60 } },
          ],
          tuning: null,
          until: 4000,
        },
      },
      {
        name: "leading while a stroke streams: the view waits for the stroke",
        input: {
          gate: { ...gate, leading: true },
          steps: [{ at: 0, kind: "camera", view: VIEW }, { at: 100, kind: "gate", ...gate, drawing: true, leading: true }, { at: 200, kind: "camera", view: { ...VIEW, x: 9 } }, { at: 900, kind: "gate", ...gate, leading: true }],
          tuning: null,
          until: 2000,
        },
      },
      {
        name: "at most 2 a second; a change inside the interval goes at the mark",
        input: { gate, steps: [{ at: 0, kind: "camera", view: VIEW }, at(10, 100, 100), at(100, 150, 100), at(300, 200, 120), at(800, 260, 150)], tuning: null, until: 3000 },
      },
      {
        name: "a move under 4 px is not sent",
        input: { gate, steps: [{ at: 0, kind: "camera", view: VIEW }, at(0, 100, 100), at(600, 102, 102), at(1200, 103, 103), at(1800, 105, 104)], tuning: null, until: 3000 },
      },
      {
        name: "nothing once the pointer has been still for 1 s",
        input: { gate: { ...gate, others: 0 }, steps: [{ at: 0, kind: "camera", view: VIEW }, at(0, 100, 100), at(200, 300, 300), { at: 1500, kind: "gate", ...gate }], tuning: null, until: 4000 },
      },
      {
        name: "leaving the board sends a null position; the camera changing sends",
        input: {
          gate,
          steps: [
            { at: 0, kind: "camera", view: VIEW },
            at(0, 100, 100),
            { at: 700, board: null, kind: "pointer", screen: null },
            { at: 1400, kind: "camera", view: { h: 400, w: 600, x: 50, y: 50 } },
          ],
          tuning: null,
          until: 3000,
        },
      },
      {
        name: "a Pencil tip rides along, rounded to 1/1000",
        input: { gate, steps: [{ at: 0, kind: "camera", view: { h: 800.12345, w: 1200, x: -0.0004, y: 0 } }, { at: 0, board: { x: 1.23456, y: 2.5 }, kind: "pointer", screen: { x: 10, y: 10 }, tip: { hover: true, x: 1.23456, y: 2.5 } }], tuning: null, until: 1000 },
      },
      {
        name: "nobody else present, hidden, a viewer, or a room of nine: nothing",
        input: {
          gate: { ...gate, others: 0 },
          steps: [
            { at: 0, kind: "camera", view: VIEW },
            at(0, 100, 100),
            { at: 100, kind: "gate", ...gate, visible: false },
            at(200, 200, 100),
            { at: 300, kind: "gate", ...gate, canBroadcast: false },
            at(400, 300, 100),
            { at: 500, kind: "gate", ...gate, others: 8, room: 9 },
            at(600, 400, 100),
          ],
          tuning: null,
          until: 2000,
        },
      },
      {
        name: "the server's tuning: 4 Hz and a room of up to 9",
        input: { gate: { ...gate, others: 8, room: 9 }, steps: [{ at: 0, kind: "camera", view: VIEW }, at(0, 100, 100), at(100, 200, 100), at(200, 300, 100), at(300, 400, 100)], tuning: { CURSOR_HZ: 4, CURSOR_ROOM_MAX: 9 }, until: 1000 },
      },
    ],
  },
];
