// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** Sharing and the live channel (spec/collaboration.md §1, §2, §4). */

const BOARD = "0e6a3c1d-4b2f-4c8e-9a1b-2c3d4e5f6a7b";
const KEY = "AbCdEfGhIjKlMnOp_r-tUv";
const ORIGIN = "https://altudraw.com";

// Ann's tree: course/ (week/ (b1), b2), trashed/ (b3); Cid owns other/.
const NODES = [
  { deleted: false, id: "course", ownerId: "ann", parentId: null },
  { deleted: false, id: "week", ownerId: "ann", parentId: "course" },
  { deleted: false, id: "b1", ownerId: "ann", parentId: "week" },
  { deleted: false, id: "b2", ownerId: "ann", parentId: "course" },
  { deleted: true, id: "trashed", ownerId: "ann", parentId: null },
  { deleted: false, id: "b3", ownerId: "ann", parentId: "trashed" },
  { deleted: false, id: "other", ownerId: "cid", parentId: null },
];
const row = (nodeId: string, role: "editor" | "viewer", userId = "bob", source: "email" | "link" = "email") => ({ nodeId, role, source, userId });

const TREE = [
  { id: "root", kind: "folder", parentId: null, sortOrder: 0 },
  { id: "z-board", kind: "canvas", parentId: "root", sortOrder: 1 },
  { id: "a-board", kind: "canvas", parentId: "root", sortOrder: 1 },
  { id: "first", kind: "canvas", parentId: "root", sortOrder: 0 },
  { id: "sub", kind: "folder", parentId: "root", sortOrder: 5 },
  { id: "deep", kind: "canvas", parentId: "sub", sortOrder: 0 },
  { id: "elsewhere", kind: "canvas", parentId: null, sortOrder: 0 },
];

export const SHARE_GROUPS: Group[] = [
  {
    fn: "share.normaliseEmail",
    cases: [
      { name: "trimmed and lower-cased", input: { email: "  Anna.Lind@Example.SE " } },
      { name: "plus addressing kept", input: { email: "bob+course@chalmers.se" } },
      { name: "no at sign", input: { email: "anna.example.se" } },
      { name: "two at signs", input: { email: "a@b@example.se" } },
      { name: "no dot in the domain", input: { email: "anna@localhost" } },
      { name: "a space inside", input: { email: "anna lind@example.se" } },
      { name: "empty", input: { email: "" } },
      { name: "too long", input: { email: `${"a".repeat(250)}@example.se` } },
    ],
  },
  {
    fn: "share.itemUrl",
    cases: [
      { name: "a board with its key", input: { id: BOARD, key: KEY, kind: "canvas", origin: ORIGIN } },
      { name: "a board without a key", input: { id: BOARD, key: null, kind: "canvas", origin: ORIGIN } },
      { name: "a folder with its key", input: { id: BOARD, key: KEY, kind: "folder", origin: ORIGIN } },
      { name: "a folder without a key", input: { id: BOARD, key: null, kind: "folder", origin: "http://127.0.0.1:3311" } },
    ],
  },
  {
    fn: "share.parseItemUrl",
    cases: [
      { name: "a board link with a key", input: { href: `${ORIGIN}/c/${BOARD}#k=${KEY}` } },
      { name: "a board link without a key", input: { href: `${ORIGIN}/c/${BOARD}` } },
      { name: "an upper-case id", input: { href: `${ORIGIN}/c/${BOARD.toUpperCase()}#k=${KEY}` } },
      { name: "a key of the wrong length", input: { href: `${ORIGIN}/c/${BOARD}#k=short` } },
      { name: "a folder link with a key", input: { href: `${ORIGIN}/app?folder=${BOARD}#k=${KEY}` } },
      { name: "a folder link without a key", input: { href: `${ORIGIN}/app?folder=${BOARD}` } },
      { name: "the library", input: { href: `${ORIGIN}/app` } },
      { name: "not a uuid", input: { href: `${ORIGIN}/c/not-a-board#k=${KEY}` } },
    ],
  },
  {
    fn: "share.effectiveRole",
    cases: [
      { name: "the owner", input: { members: [], node: "b1", nodes: NODES, user: "ann" } },
      { name: "the owner of a deleted board", input: { members: [], node: "b3", nodes: NODES, user: "ann" } },
      { name: "from the folder above", input: { members: [row("course", "viewer")], node: "b1", nodes: NODES, user: "bob" } },
      { name: "the highest role wins, the nearest root is named", input: { members: [row("course", "editor"), row("week", "viewer", "bob", "link")], node: "b1", nodes: NODES, user: "bob" } },
      { name: "a row on the board itself", input: { members: [row("b2", "editor")], node: "b2", nodes: NODES, user: "bob" } },
      { name: "another user's row gives nothing", input: { members: [row("course", "editor", "cid")], node: "b1", nodes: NODES, user: "bob" } },
      { name: "a deleted folder gives nothing", input: { members: [row("trashed", "editor")], node: "b3", nodes: NODES, user: "bob" } },
      { name: "an unknown node", input: { members: [row("course", "editor")], node: "nowhere", nodes: NODES, user: "bob" } },
      { name: "a row below gives nothing above", input: { members: [row("b1", "editor")], node: "week", nodes: NODES, user: "bob" } },
    ],
  },
  {
    fn: "share.shareRoots",
    cases: [
      { name: "nothing shared", input: { members: [], nodes: NODES, user: "bob" } },
      { name: "a folder and a board in it: only the folder", input: { members: [row("course", "viewer"), row("b1", "editor")], nodes: NODES, user: "bob" } },
      { name: "two owners", input: { members: [row("b2", "editor"), row("other", "viewer")], nodes: NODES, user: "bob" } },
      { name: "a deleted root is left out", input: { members: [row("trashed", "editor"), row("b3", "viewer")], nodes: NODES, user: "bob" } },
      { name: "the owner's own rows are left out", input: { members: [row("course", "editor", "ann")], nodes: NODES, user: "ann" } },
    ],
  },
  {
    fn: "share.sortShared",
    cases: [
      {
        name: "last opened: newest first, never opened last",
        input: {
          entries: [
            { lastOpenedAt: null, nodeId: "a", sharedAt: "2026-12-03T10:00:00Z" },
            { lastOpenedAt: "2026-12-01T10:00:00Z", nodeId: "b", sharedAt: "2026-11-01T10:00:00Z" },
            { lastOpenedAt: "2026-12-02T10:00:00Z", nodeId: "c", sharedAt: "2026-11-02T10:00:00Z" },
            { lastOpenedAt: null, nodeId: "d", sharedAt: "2026-12-04T10:00:00Z" },
          ],
          mode: "lastOpened",
        },
      },
      {
        name: "date shared: newest first",
        input: {
          entries: [
            { lastOpenedAt: "2026-12-02T10:00:00Z", nodeId: "a", sharedAt: "2026-11-01T10:00:00Z" },
            { lastOpenedAt: null, nodeId: "b", sharedAt: "2026-12-01T10:00:00Z" },
            { lastOpenedAt: null, nodeId: "c", sharedAt: "2026-11-15T10:00:00Z" },
          ],
          mode: "dateShared",
        },
      },
      {
        name: "ties by node id",
        input: {
          entries: [
            { lastOpenedAt: null, nodeId: "y", sharedAt: "2026-12-01T10:00:00Z" },
            { lastOpenedAt: null, nodeId: "x", sharedAt: "2026-12-01T10:00:00Z" },
          ],
          mode: "lastOpened",
        },
      },
    ],
  },
  {
    fn: "share.shareMarks",
    cases: [
      { name: "never opened", input: { openedAt: null, setAside: false, state: "ok" } },
      { name: "opened, nothing to say", input: { openedAt: "2026-12-01T10:00:00Z", setAside: false, state: "ok" } },
      { name: "all three, in order", input: { openedAt: null, setAside: true, state: "paused" } },
      { name: "paused with edits set aside", input: { openedAt: "2026-12-01T10:00:00Z", setAside: true, state: "paused" } },
    ],
  },
  {
    fn: "share.duplicatePlan",
    cases: [
      { name: "a folder: folders first, then sort order, then id", input: { limited: false, maxCanvases: null, nodes: TREE, root: "root", usedCanvases: 0 } },
      { name: "one board", input: { limited: true, maxCanvases: 3, nodes: TREE, root: "a-board", usedCanvases: 2 } },
      { name: "a limited plan without room", input: { limited: true, maxCanvases: 3, nodes: TREE, root: "root", usedCanvases: 0 } },
      { name: "exactly at the limit", input: { limited: true, maxCanvases: 4, nodes: TREE, root: "root", usedCanvases: 0 } },
      { name: "an unlimited plan over the free limit", input: { limited: false, maxCanvases: 3, nodes: TREE, root: "root", usedCanvases: 3 } },
      { name: "an unknown root copies nothing", input: { limited: true, maxCanvases: 3, nodes: TREE, root: "gone", usedCanvases: 3 } },
    ],
  },
  {
    fn: "share.initials",
    cases: [
      { name: "two words", input: { name: "Anna Lind" } },
      { name: "one word, lower case", input: { name: "anna" } },
      { name: "three words: first and last", input: { name: "Åsa-Britt von Ek" } },
      { name: "extra white space", input: { name: "  Bob \t Berg  " } },
      { name: "only white space", input: { name: "   " } },
      { name: "an emoji with a modifier is one grapheme", input: { name: "👍🏽 Team" } },
    ],
  },
  {
    fn: "share.defaultColour",
    cases: [
      { name: "a user id", input: { userId: "11111111-1111-4111-8111-111111111111" } },
      { name: "upper case gives the same colour", input: { userId: BOARD.toUpperCase() } },
      { name: "lower case", input: { userId: BOARD } },
      { name: "another user id", input: { userId: "22222222-2222-4222-8222-222222222222" } },
    ],
  },
  {
    fn: "share.cleanDisplayName",
    cases: [
      { name: "trimmed", input: { name: "  Bob  " } },
      { name: "empty", input: { name: "  " } },
      { name: "40 characters", input: { name: "x".repeat(40) } },
      { name: "41 characters", input: { name: "x".repeat(41) } },
      { name: "a control character", input: { name: "Bob\u0007" } },
      { name: "non-Latin letters", input: { name: "Åsa Ölund" } },
    ],
  },
  {
    fn: "share.boardTopic",
    cases: [
      { name: "lower-cased", input: { boardId: BOARD.toUpperCase(), epoch: 0 } },
      { name: "a later epoch", input: { boardId: BOARD, epoch: 12 } },
    ],
  },
  {
    fn: "share.parseBoardTopic",
    cases: [
      { name: "well formed", input: { topic: `board:${BOARD}:3` } },
      { name: "epoch zero", input: { topic: `board:${BOARD}:0` } },
      { name: "a leading zero", input: { topic: `board:${BOARD}:03` } },
      { name: "upper case", input: { topic: `board:${BOARD.toUpperCase()}:3` } },
      { name: "no epoch", input: { topic: `board:${BOARD}` } },
      { name: "another prefix", input: { topic: `cursor:${BOARD}:1` } },
    ],
  },
  {
    fn: "share.tuningFrom",
    cases: [
      { name: "nothing set", input: { overrides: null } },
      { name: "known keys over the defaults", input: { overrides: { GAP_WAIT_MS: 100, live_enabled: false } } },
      { name: "wrong types, negatives and unknown keys are ignored", input: { overrides: { LIVE_UPLOAD_MS: -1, PATCH_BROADCAST_MAX: "big", live_enabled: 0, other: 3 } } },
      { name: "an array is ignored", input: { overrides: [1, 2] } },
      { name: "live_strokes off keeps the channel; phase-3 numbers", input: { overrides: { GHOST_TIMEOUT_MS: 8000, LIVE_BATCH_MS: 100, LIVE_MAX_POINTS: 256, LIVE_PLAYBACK_DELAY_MS: 150, live_strokes: false } } },
      { name: "teaching off; phase-4 numbers", input: { overrides: { LASER_FADE_MS: 1000, PING_HOLD_MS: 400, PING_MS: 800, REACTION_MIN_MS: 2000, REACTION_MS: 5000, teaching_enabled: false } } },
    ],
  },
  {
    fn: "share.patchDecision",
    cases: [
      { name: "already merged", input: { decodes: true, hasBody: true, rowSeq: 5, seq: 5 } },
      { name: "older", input: { decodes: true, hasBody: true, rowSeq: 5, seq: 3 } },
      { name: "the next one with a body", input: { decodes: true, hasBody: true, rowSeq: 5, seq: 6 } },
      { name: "the next one without a body", input: { decodes: false, hasBody: false, rowSeq: 5, seq: 6 } },
      { name: "the next one, a body that does not decode", input: { decodes: false, hasBody: true, rowSeq: 5, seq: 6 } },
      { name: "a gap", input: { decodes: true, hasBody: true, rowSeq: 5, seq: 8 } },
    ],
  },
  {
    fn: "share.tokenBucket",
    cases: [
      { name: "the burst, then empty", input: { burst: 10, rate: 6, takes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] } },
      { name: "refills at the rate", input: { burst: 2, rate: 6, takes: [0, 0, 0, 100, 167, 334, 340] } },
      { name: "never more than the burst saved", input: { burst: 2, rate: 6, takes: [10_000, 10_000, 10_000] } },
    ],
  },
  {
    fn: "share.patchThrottle",
    cases: [
      { name: "one patch goes at once with its body", input: { maxBody: 262144, minMs: 2000, stored: [{ at: 0, body: "AQ==", seq: 1 }], until: 5000 } },
      {
        name: "one waiting patch goes at the mark with its body",
        input: { maxBody: 262144, minMs: 2000, stored: [{ at: 0, body: "AQ==", seq: 1 }, { at: 500, body: "Ag==", seq: 2 }], until: 5000 },
      },
      {
        name: "several waiting go as the highest seq without a body",
        input: {
          maxBody: 262144,
          minMs: 2000,
          stored: [
            { at: 0, body: "AQ==", seq: 1 },
            { at: 500, body: "Ag==", seq: 2 },
            { at: 1000, body: "Aw==", seq: 3 },
            { at: 4500, body: "BA==", seq: 4 },
          ],
          until: 8000,
        },
      },
      { name: "a body over the limit is left out", input: { maxBody: 4, minMs: 2000, stored: [{ at: 0, body: "AAAAAA==", seq: 7 }], until: 1000 } },
      { name: "no stored body", input: { maxBody: 262144, minMs: 2000, stored: [{ at: 0, body: null, seq: 9 }], until: 1000 } },
    ],
  },
];

// ── Phase-1 rules added with phase 2 (spec/collaboration.md §1.2, §2.7, §2.9) ──

const dated = (userId: string, nodeId: string, createdAt: string) => ({ createdAt, nodeId, userId });
const SCOPE = ["course", "week", "b1"];
const member = (userId: string, role: "editor" | "viewer", source: "email" | "link") => ({ role, source, userId });
const LINK_MEMBERS = [member("bob", "editor", "email"), member("cid", "editor", "link"), member("dan", "viewer", "link")];
// course/old/ is in the Trash with inold/ still marked live inside it; b4 is a deleted board in course/.
const GUARD_NODES = [
  ...NODES,
  { deleted: true, id: "old", ownerId: "ann", parentId: "course" },
  { deleted: false, id: "inold", ownerId: "ann", parentId: "old" },
  { deleted: true, id: "b4", ownerId: "ann", parentId: "course" },
];
const guard = (user: string, change: object, members: object[], sharingActive = true) => ({ change, members, nodes: GUARD_NODES, sharingActive, user });

SHARE_GROUPS.push(
  {
    fn: "share.liveSet",
    cases: [
      {
        name: "the owner, the board's own members, then each folder above, nearest first",
        input: {
          max: 30,
          members: [
            dated("dan", "course", "2026-12-01T09:00:00Z"),
            dated("cid", "week", "2026-12-02T09:00:00Z"),
            dated("bob", "b1", "2026-12-03T09:00:00Z"),
            dated("eve", "week", "2026-12-01T09:00:00Z"),
          ],
          owner: "ann",
          scope: SCOPE,
        },
      },
      {
        name: "the first max people only",
        input: {
          max: 2,
          members: [dated("dan", "course", "2026-12-01T09:00:00Z"), dated("cid", "b1", "2026-12-02T09:00:00Z"), dated("bob", "b1", "2026-12-01T09:00:00Z")],
          owner: "ann",
          scope: SCOPE,
        },
      },
      {
        name: "a person on several levels counts at the nearest",
        input: {
          max: 30,
          members: [dated("bob", "course", "2026-11-01T09:00:00Z"), dated("bob", "b1", "2026-12-05T09:00:00Z"), dated("cid", "b1", "2026-12-01T09:00:00Z")],
          owner: "ann",
          scope: SCOPE,
        },
      },
      {
        name: "ties by user id; rows outside the scope or on deleted nodes do not count",
        input: {
          deleted: ["week"],
          max: 30,
          members: [
            dated("zed", "b1", "2026-12-01T09:00:00Z"),
            dated("amy", "b1", "2026-12-01T09:00:00Z"),
            dated("cid", "week", "2026-12-01T09:00:00Z"),
            dated("dan", "other", "2026-12-01T09:00:00Z"),
          ],
          owner: "ann",
          scope: SCOPE,
        },
      },
      { name: "no limit", input: { max: null, members: [dated("bob", "b1", "2026-12-01T09:00:00Z")], owner: "ann", scope: SCOPE } },
    ],
  },
  {
    fn: "share.generalAccessChange",
    cases: [
      { name: "restricted removes the link members and rotates", input: { members: LINK_MEMBERS, mode: "restricted", role: "editor" } },
      { name: "a lower link role downgrades and rotates", input: { members: LINK_MEMBERS, mode: "link", role: "viewer" } },
      { name: "a higher link role upgrades without rotating", input: { members: LINK_MEMBERS, mode: "link", role: "editor" } },
      { name: "restricted with no link members rotates nothing", input: { members: [member("bob", "viewer", "email")], mode: "restricted", role: "viewer" } },
    ],
  },
  {
    fn: "share.memberGuard",
    cases: [
      { name: "an editor renames a board inside the shared folder", input: guard("bob", { id: "b1", op: "update", patch: { name: "Week 1" } }, [row("course", "editor")]) },
      { name: "the share root itself is the owner's", input: guard("bob", { id: "course", op: "update", patch: { name: "Mine" } }, [row("course", "editor")]) },
      { name: "a viewer cannot rename", input: guard("bob", { id: "b1", op: "update", patch: { name: "x" } }, [row("course", "viewer")]) },
      { name: "a paused editor", input: guard("bob", { id: "b1", op: "update", patch: { name: "x" } }, [row("course", "editor")], false) },
      { name: "a non-member is left to row-level security", input: guard("cid", { id: "b1", op: "update", patch: { name: "x" } }, [row("course", "editor")]) },
      { name: "a soft delete is allowed", input: guard("bob", { id: "b2", op: "update", patch: { deleted: true } }, [row("course", "editor")]) },
      { name: "restoring is the owner's", input: guard("bob", { id: "b4", op: "update", patch: { deleted: false } }, [row("course", "editor")]) },
      { name: "another column is the owner's", input: guard("bob", { id: "b1", op: "update", patch: { owner_id: "bob" } }, [row("course", "editor")]) },
      { name: "moving within the tree", input: guard("bob", { id: "b1", op: "update", patch: { parent_id: "course" } }, [row("course", "editor")]) },
      { name: "moving out of the tree", input: guard("bob", { id: "b1", op: "update", patch: { parent_id: null } }, [row("course", "editor")]) },
      { name: "inside a deleted folder no rename", input: guard("bob", { id: "inold", op: "update", patch: { name: "x" } }, [row("course", "editor")]) },
      { name: "inside a deleted folder the soft delete is allowed", input: guard("bob", { id: "inold", op: "update", patch: { deleted: true } }, [row("course", "editor")]) },
      { name: "rows on a folder in the Trash give no role", input: guard("bob", { id: "b3", op: "update", patch: { name: "x" } }, [row("trashed", "editor")]) },
      { name: "the owner may do anything", input: guard("ann", { id: "course", op: "update", patch: { owner_id: "x" } }, []) },
      { name: "an editor adds a board to the folder", input: guard("bob", { op: "insert", ownerId: "ann", parentId: "week" }, [row("course", "editor")]) },
      { name: "a viewer cannot add", input: guard("bob", { op: "insert", ownerId: "ann", parentId: "week" }, [row("course", "viewer")]) },
      { name: "a paused editor cannot add", input: guard("bob", { op: "insert", ownerId: "ann", parentId: "week" }, [row("course", "editor")], false) },
      { name: "an insert at the top level is the user's own", input: guard("bob", { op: "insert", ownerId: "bob", parentId: null }, []) },
      { name: "an insert with no role is left to row-level security", input: guard("cid", { op: "insert", ownerId: "ann", parentId: "week" }, []) },
    ],
  }
);
