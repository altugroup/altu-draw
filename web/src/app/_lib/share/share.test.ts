// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import {
  boardTopic,
  DEFAULT_TUNING,
  parseBoardTopic,
  patchDecision,
  PatchBroadcaster,
  readKick,
  readPatchMessage,
  readRotate,
  TokenBucket,
  tuningFrom,
  type Clock,
  type PatchMessage,
} from "../sync/realtime";
import {
  cleanDisplayName,
  defaultColour,
  duplicatePlan,
  effectiveRole,
  initials,
  itemUrl,
  normaliseEmail,
  parseItemUrl,
  PRESENCE_COLOURS,
  shareMarks,
  shareRoots,
  sortShared,
  type MemberRow,
  type TreeNode,
} from "./logic";

const ID = "0e6a3c1d-4b2f-4c8e-9a1b-2c3d4e5f6a7b";
const KEY = "AbCdEfGhIjKlMnOpQrStUv";

/** A clock the test moves by hand. */
class ManualClock implements Clock {
  t = 0;
  private timers: { at: number; run: () => void }[] = [];
  now = () => this.t;
  later = (run: () => void, ms: number) => {
    const timer = { at: this.t + ms, run };
    this.timers.push(timer);
    return timer;
  };
  clear = (timer: unknown) => {
    this.timers = this.timers.filter((entry) => entry !== timer);
  };
  advance(ms: number) {
    const end = this.t + ms;
    for (;;) {
      const next = this.timers.filter((entry) => entry.at <= end).sort((a, b) => a.at - b.at)[0];
      if (!next) break;
      this.timers = this.timers.filter((entry) => entry !== next);
      this.t = next.at;
      next.run();
    }
    this.t = end;
  }
}

describe("share logic", () => {
  it("normalises an address, refusing what is not one", () => {
    expect(normaliseEmail("  Anna.Lind@Example.SE ")).toBe("anna.lind@example.se");
    expect(normaliseEmail("no-at-sign")).toBeNull();
    expect(normaliseEmail("a@b")).toBeNull();
    expect(normaliseEmail("")).toBeNull();
  });

  it("builds and parses board and folder links, the key in the fragment", () => {
    const board = itemUrl("https://altudraw.com", { id: ID, key: KEY, kind: "canvas" });
    expect(board).toBe(`https://altudraw.com/c/${ID}#k=${KEY}`);
    expect(parseItemUrl(board)).toEqual({ id: ID, key: KEY, kind: "canvas" });
    const folder = itemUrl("https://altudraw.com", { id: ID, key: null, kind: "folder" });
    expect(folder).toBe(`https://altudraw.com/app?folder=${ID}`);
    expect(parseItemUrl(folder)).toEqual({ id: ID, key: null, kind: "folder" });
    expect(parseItemUrl(`https://altudraw.com/c/${ID.toUpperCase()}#k=${KEY}`)?.id).toBe(ID);
    expect(parseItemUrl(`https://altudraw.com/c/${ID}#k=short`)).toEqual({ id: ID, key: null, kind: "canvas" });
    expect(parseItemUrl("https://altudraw.com/app")).toBeNull();
  });

  const nodes: TreeNode[] = [
    { deleted: false, id: "f1", ownerId: "ann", parentId: null },
    { deleted: false, id: "f2", ownerId: "ann", parentId: "f1" },
    { deleted: false, id: "c1", ownerId: "ann", parentId: "f2" },
    { deleted: true, id: "f3", ownerId: "ann", parentId: null },
    { deleted: false, id: "c3", ownerId: "ann", parentId: "f3" },
  ];

  it("gives the highest role on the node or above it, from the nearest share root", () => {
    const members: MemberRow[] = [
      { nodeId: "f1", role: "editor", source: "email", userId: "bob" },
      { nodeId: "f2", role: "viewer", source: "link", userId: "bob" },
    ];
    expect(effectiveRole({ members, node: "c1", nodes, user: "bob" })).toEqual({ role: "editor", shareRoot: "f2" });
    expect(effectiveRole({ members, node: "c1", nodes, user: "ann" })).toEqual({ role: "owner", shareRoot: null });
    expect(effectiveRole({ members, node: "c1", nodes, user: "cid" })).toEqual({ role: null, shareRoot: null });
    // Rows on a deleted folder count for nothing.
    expect(effectiveRole({ members: [{ nodeId: "f3", role: "editor", source: "email", userId: "bob" }], node: "c3", nodes, user: "bob" }).role).toBeNull();
  });

  it("lists share roots without nodes under another root of the user", () => {
    const members: MemberRow[] = [
      { nodeId: "f1", role: "viewer", source: "email", userId: "bob" },
      { nodeId: "c1", role: "editor", source: "email", userId: "bob" },
      { nodeId: "f3", role: "editor", source: "email", userId: "bob" },
    ];
    expect(shareRoots({ members, nodes, user: "bob" })).toEqual([{ nodeId: "f1", role: "viewer" }]);
  });

  it("sorts Shared with me by last opened (never opened last) or date shared", () => {
    const entries = [
      { lastOpenedAt: null, nodeId: "a", sharedAt: "2026-12-03T10:00:00Z" },
      { lastOpenedAt: "2026-12-01T10:00:00Z", nodeId: "b", sharedAt: "2026-11-01T10:00:00Z" },
      { lastOpenedAt: "2026-12-02T10:00:00Z", nodeId: "c", sharedAt: "2026-11-02T10:00:00Z" },
    ];
    expect(sortShared(entries, "lastOpened").map((entry) => entry.nodeId)).toEqual(["c", "b", "a"]);
    expect(sortShared(entries, "dateShared").map((entry) => entry.nodeId)).toEqual(["a", "c", "b"]);
    expect(shareMarks({ openedAt: null, setAside: true, state: "paused" })).toEqual(["new", "paused", "notSaved"]);
    expect(shareMarks({ openedAt: "2026-12-01T00:00:00Z", setAside: false, state: "ok" })).toEqual([]);
  });

  it("plans a duplicate: folders first, sort order, and the paywall", () => {
    const tree = [
      { id: "root", kind: "folder" as const, parentId: null, sortOrder: 0 },
      { id: "b2", kind: "canvas" as const, parentId: "root", sortOrder: 2 },
      { id: "b1", kind: "canvas" as const, parentId: "root", sortOrder: 1 },
      { id: "sub", kind: "folder" as const, parentId: "root", sortOrder: 9 },
      { id: "b3", kind: "canvas" as const, parentId: "sub", sortOrder: 0 },
    ];
    expect(duplicatePlan({ limited: false, maxCanvases: 3, nodes: tree, root: "root", usedCanvases: 3 })).toEqual({
      action: "copy",
      canvases: 3,
      order: ["root", "sub", "b3", "b1", "b2"],
    });
    expect(duplicatePlan({ limited: true, maxCanvases: 3, nodes: tree, root: "root", usedCanvases: 1 }).action).toBe("paywall");
    expect(duplicatePlan({ limited: true, maxCanvases: 3, nodes: tree, root: "b1", usedCanvases: 2 })).toEqual({ action: "copy", canvases: 1, order: ["b1"] });
  });

  it("names people: initials, default colour and clean names", () => {
    expect(initials("Anna Lind")).toBe("AL");
    expect(initials("anna")).toBe("A");
    expect(initials("Åsa-Britt  von Ek")).toBe("ÅE");
    expect(initials("   ")).toBe("");
    expect(PRESENCE_COLOURS).toHaveLength(8);
    const colour = defaultColour(ID);
    expect(colour).toBe(defaultColour(ID.toUpperCase()));
    expect(colour).toBeGreaterThanOrEqual(0);
    expect(colour).toBeLessThan(8);
    expect(cleanDisplayName("  Bob ")).toBe("Bob");
    expect(cleanDisplayName("")).toBeNull();
    expect(cleanDisplayName("x".repeat(41))).toBeNull();
    expect(cleanDisplayName("a\u0007b")).toBeNull();
  });
});

describe("realtime", () => {
  it("reads tuning over the defaults, ignoring what does not fit", () => {
    expect(tuningFrom(null)).toEqual(DEFAULT_TUNING);
    const tuning = tuningFrom({ GAP_WAIT_MS: 100, LIVE_UPLOAD_MS: -1, live_enabled: false, other: 3, PATCH_BROADCAST_MAX: "big" });
    expect(tuning.GAP_WAIT_MS).toBe(100);
    expect(tuning.LIVE_UPLOAD_MS).toBe(DEFAULT_TUNING.LIVE_UPLOAD_MS);
    expect(tuning.PATCH_BROADCAST_MAX).toBe(DEFAULT_TUNING.PATCH_BROADCAST_MAX);
    expect(tuning.live_enabled).toBe(false);
  });

  it("names the board topic in lower case and parses it back", () => {
    expect(boardTopic(ID.toUpperCase(), 3)).toBe(`board:${ID}:3`);
    expect(parseBoardTopic(`board:${ID}:3`)).toEqual({ boardId: ID, epoch: 3 });
    expect(parseBoardTopic(`board:${ID}:03`)).toBeNull();
    expect(parseBoardTopic(`board:${ID.toUpperCase()}:3`)).toBeNull();
  });

  it("reads messages it knows and decides what a patch needs", () => {
    expect(readPatchMessage({ patch_b64: "AA==", seq: 4, v: 1 })).toEqual({ patch_b64: "AA==", seq: 4, v: 1 });
    expect(readPatchMessage({ seq: 4, v: 2 })).toBeNull();
    expect(readPatchMessage({ seq: 0, v: 1 })).toBeNull();
    expect(readKick({ reason: "removed", userId: "u", v: 1 })).toEqual({ reason: "removed", userId: "u" });
    expect(readRotate({ epoch: 2, v: 1 })).toEqual({ epoch: 2 });
    expect(readRotate({ epoch: -1, v: 1 })).toBeNull();
    expect(patchDecision(5, 5, true, true)).toBe("ignore");
    expect(patchDecision(5, 6, true, true)).toBe("merge");
    expect(patchDecision(5, 6, true, false)).toBe("catch-up");
    expect(patchDecision(5, 6, false, true)).toBe("catch-up");
    expect(patchDecision(5, 8, true, true)).toBe("catch-up");
  });

  it("takes tokens at the rate with a burst", () => {
    const bucket = new TokenBucket(6, 10, 0);
    for (let i = 0; i < 10; i += 1) expect(bucket.take(0)).toBe(true);
    expect(bucket.take(0)).toBe(false);
    expect(bucket.waitMs(0)).toBe(167);
    expect(bucket.take(167)).toBe(true);
    expect(bucket.take(10_000)).toBe(true);
  });

  it("broadcasts at most one patch per interval; several waiting go as the highest seq without a body", () => {
    const clock = new ManualClock();
    const sent: PatchMessage[] = [];
    const broadcaster = new PatchBroadcaster((message) => sent.push(message), () => DEFAULT_TUNING, new TokenBucket(6, 10, 0), clock);
    broadcaster.stored(1, "AQ==");
    expect(sent).toEqual([{ patch_b64: "AQ==", seq: 1, v: 1 }]);
    clock.advance(500);
    broadcaster.stored(2, "Ag==");
    clock.advance(500);
    broadcaster.stored(3, "Aw==");
    expect(sent).toHaveLength(1);
    clock.advance(1000);
    expect(sent).toEqual([{ patch_b64: "AQ==", seq: 1, v: 1 }, { seq: 3, v: 1 }]);
    clock.advance(1000);
    broadcaster.stored(4, "BA==");
    clock.advance(1000);
    expect(sent.at(-1)).toEqual({ patch_b64: "BA==", seq: 4, v: 1 });
  });

  it("leaves out a body over the limit", () => {
    const clock = new ManualClock();
    const sent: PatchMessage[] = [];
    const tuning = { ...DEFAULT_TUNING, PATCH_BROADCAST_MAX: 4 };
    const broadcaster = new PatchBroadcaster((message) => sent.push(message), () => tuning, new TokenBucket(6, 10, 0), clock);
    broadcaster.stored(7, "AAAAAA==");
    expect(sent).toEqual([{ seq: 7, v: 1 }]);
    broadcaster.stored(8, "AA==");
    broadcaster.dispose();
    clock.advance(5000);
    expect(sent).toHaveLength(1);
  });
});
