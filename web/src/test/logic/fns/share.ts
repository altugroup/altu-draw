// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  cleanDisplayName,
  defaultColour,
  duplicatePlan,
  effectiveRole,
  generalAccessChange,
  initials,
  itemUrl,
  liveSet,
  memberGuard,
  normaliseEmail,
  parseItemUrl,
  shareMarks,
  shareRoots,
  sortShared,
  type DatedMember,
  type DuplicateNode,
  type MemberChange,
  type MemberRow,
  type NodeMember,
  type SharedSort,
  type SortableShare,
  type TreeNode,
} from "../../../app/_lib/share/logic";
import {
  boardTopic,
  parseBoardTopic,
  patchDecision,
  PatchBroadcaster,
  TokenBucket,
  tuningFrom,
  type Clock,
  type PatchMessage,
} from "../../../app/_lib/sync/realtime";
import { area, type FnSpec, type In } from "../harness";

/** A clock that only moves when told to: timers run in time order. */
export function manualClock() {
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
  const advanceTo = (end: number) => {
    for (;;) {
      const next = timers.filter((entry) => entry.at <= end).sort((a, b) => a.at - b.at)[0];
      if (!next) break;
      timers = timers.filter((entry) => entry !== next);
      now = next.at;
      next.run();
    }
    now = Math.max(now, end);
  };
  return { advanceTo, clock, now: () => now };
}

/** Sharing and the live channel (spec/collaboration.md). */
export const SHARE_FNS: FnSpec[] = [
  ...area("share", "_lib/share/logic.ts", {
    "share.normaliseEmail": {
      input: { email: "string (as typed)" },
      notes: "Trimmed and lower-cased; null when it is not an address (one @, a dot in the domain, no spaces, at most 254 characters).",
      output: "string | null",
      run: (i: In) => normaliseEmail(i.email as string),
    },
    "share.itemUrl": {
      input: { id: "uuid", key: "string | null (22 characters)", kind: "canvas | folder", origin: "string" },
      notes: "A board is /c/<id>, a folder /app?folder=<id>; the key, when there is one, goes in the fragment as #k=<key>.",
      output: "string",
      run: (i: In) => itemUrl(i.origin as string, { id: i.id as string, key: i.key as string | null, kind: i.kind as "canvas" | "folder" }),
    },
    "share.parseItemUrl": {
      input: { href: "string (a full URL)" },
      notes: "The board or folder a link names (id lower-cased) and its key; a key that is not 22 URL-safe characters is null; null for any other URL.",
      output: "{ id, key, kind } | null",
      run: (i: In) => parseItemUrl(i.href as string),
    },
    "share.effectiveRole": {
      input: { members: "{ nodeId, role, source, userId }[]", node: "id", nodes: "{ deleted, id, ownerId, parentId }[]", user: "id" },
      notes: "owner for the node's owner (even deleted); else, unless deleted, the highest role on the node or a folder above it among rows on nodes that are not deleted; shareRoot is the nearest such node.",
      output: "{ role: owner | editor | viewer | null, shareRoot: id | null }",
      run: (i: In) => effectiveRole({ members: i.members as MemberRow[], node: i.node as string, nodes: i.nodes as TreeNode[], user: i.user as string }),
    },
    "share.shareRoots": {
      input: { members: "{ nodeId, role, source, userId }[]", nodes: "{ deleted, id, ownerId, parentId }[]", user: "id" },
      notes: "Shared with me: nodes with a row of the user, not deleted, not the user's own, with no row of the user on a folder above; by node id.",
      output: "{ nodeId, role }[]",
      run: (i: In) => shareRoots({ members: i.members as MemberRow[], nodes: i.nodes as TreeNode[], user: i.user as string }),
    },
    "share.sortShared": {
      input: { entries: "{ lastOpenedAt: ISO | null, nodeId, sharedAt: ISO }[]", mode: "lastOpened | dateShared" },
      notes: "Last opened: newest open first, never opened after all opened ones, then by date shared. Date shared: newest first. Ties by node id ascending.",
      output: "node ids in page order",
      run: (i: In) => sortShared(i.entries as SortableShare[], i.mode as SharedSort).map((entry) => entry.nodeId),
    },
    "share.shareMarks": {
      input: { openedAt: "ISO | null", setAside: "boolean", state: "ok | paused" },
      notes: "The card's marks in this order: new (never opened), paused, notSaved (set-aside edits on this device).",
      output: "(new | paused | notSaved)[]",
      run: (i: In) => shareMarks({ openedAt: i.openedAt as string | null, setAside: i.setAside as boolean, state: i.state as "ok" | "paused" }),
    },
    "share.duplicatePlan": {
      input: { limited: "boolean", maxCanvases: "number | null", nodes: "{ id, kind, parentId, sortOrder }[]", root: "id", usedCanvases: "number" },
      notes: "Copy order: the root, then depth first, each folder's folders before its boards, each by sort order then id. paywall when a limited plan would pass maxCanvases.",
      output: "{ action: copy | paywall, canvases, order }",
      run: (i: In) =>
        duplicatePlan({
          limited: i.limited as boolean,
          maxCanvases: i.maxCanvases as number | null,
          nodes: i.nodes as DuplicateNode[],
          root: i.root as string,
          usedCanvases: i.usedCanvases as number,
        }),
    },
    "share.initials": {
      input: { name: "string" },
      notes: "First grapheme of the first word and, with two or more words, of the last; upper-cased; words split on Unicode white space.",
      output: "string",
      run: (i: In) => initials(i.name as string),
    },
    "share.defaultColour": {
      input: { userId: "uuid" },
      notes: "FNV-1a 32 over the UTF-8 of the lower-cased id, mod 8.",
      output: "number 0–7",
      run: (i: In) => defaultColour(i.userId as string),
    },
    "share.cleanDisplayName": {
      input: { name: "string" },
      notes: "Trimmed; null when empty, longer than 40 code points, or with a control character.",
      output: "string | null",
      run: (i: In) => cleanDisplayName(i.name as string),
    },
    "share.liveSet": {
      input: { deleted: "id[] (nodes in the Trash)", max: "number | null (share_max_members)", members: "{ createdAt: ISO, nodeId, userId }[]", owner: "id", scope: "id[] (the board's folders from the top, then the board)" },
      notes: "The SQL in_live_set: the owner, then the first max people; each person at their nearest node of the scope (earliest row there), ordered nearest node first, then createdAt, then user id. Rows on deleted nodes or outside the scope do not count.",
      output: "user ids in live-set order (owner first)",
      run: (i: In) => liveSet({ deleted: i.deleted as string[], max: i.max as number | null, members: i.members as DatedMember[], owner: i.owner as string, scope: i.scope as string[] }),
    },
    "share.generalAccessChange": {
      input: { members: "{ role, source, userId }[] (one node's rows)", mode: "restricted | link", role: "editor | viewer" },
      notes: "set_link_access: restricted removes every link-source member; link sets every link-source member to the role; email members never change. rotate when anyone lost access or went editor → viewer.",
      output: "{ members, rotate: boolean }",
      run: (i: In) => generalAccessChange({ members: i.members as NodeMember[], mode: i.mode as "restricted" | "link", role: i.role as "editor" | "viewer" }),
    },
    "share.memberGuard": {
      input: {
        change: "{ op: insert, ownerId, parentId } | { op: update, id, patch: { column: value } (only the columns that change) }",
        members: "{ nodeId, role, source, userId }[]",
        nodes: "{ deleted, id, ownerId, parentId }[]",
        sharingActive: "boolean (the tree owner's sharing_active)",
        user: "id (the caller)",
      },
      notes: "library_nodes_member_guard. Update: edit rights from a folder strictly above the node; columns name, sort_order, parent_id, deleted (false → true only); inside a deleted folder only the soft delete; a new parent must be editable. rls: no role, left to row-level security.",
      output: "allowed | rls | owner_only | sharing_paused",
      run: (i: In) =>
        memberGuard({ change: i.change as MemberChange, members: i.members as MemberRow[], nodes: i.nodes as TreeNode[], sharingActive: i.sharingActive as boolean, user: i.user as string }),
    },
  }),
  ...area("share", "_lib/sync/realtime.ts", {
    "share.boardTopic": {
      input: { boardId: "uuid (any case)", epoch: "number" },
      notes: "board:<lower-case uuid>:<decimal epoch>.",
      output: "string",
      run: (i: In) => boardTopic(i.boardId as string, i.epoch as number),
    },
    "share.parseBoardTopic": {
      input: { topic: "string" },
      notes: "The SQL board_topic: lower-case uuid, epoch without leading zeros; null otherwise.",
      output: "{ boardId, epoch } | null",
      run: (i: In) => parseBoardTopic(i.topic as string),
    },
    "share.tuningFrom": {
      input: { overrides: "object | null (app_config.realtime_tuning)" },
      notes: "Known keys over the defaults; numbers finite and ≥ 0, live_enabled a boolean; anything else ignored.",
      output: "the tuning",
      run: (i: In) => tuningFrom(i.overrides),
    },
    "share.patchDecision": {
      input: { decodes: "boolean", hasBody: "boolean", rowSeq: "number", seq: "number" },
      notes: "ignore when seq ≤ rowSeq; merge when seq is the next one with a body that decodes; otherwise catch-up.",
      output: "ignore | merge | catch-up",
      run: (i: In) => patchDecision(i.rowSeq as number, i.seq as number, i.hasBody as boolean, i.decodes as boolean),
    },
    "share.tokenBucket": {
      input: { burst: "number", rate: "number (per second)", takes: "number[] (ms, ascending)" },
      kind: "sequence",
      notes: "Starts full at t=0; each take at its time gets a token or not.",
      symbol: "TokenBucket",
      output: "boolean[]",
      run: (i: In) => {
        const bucket = new TokenBucket(i.rate as number, i.burst as number, 0);
        return (i.takes as number[]).map((at) => bucket.take(at));
      },
    },
    "share.patchThrottle": {
      input: { maxBody: "number", minMs: "number", stored: "{ at: ms, body: string | null, seq }[] (ascending)", until: "ms" },
      notes: "Patches stored at the given times (bucket 6/s burst 10): at most one broadcast per minMs; several waiting go as one message with the highest seq and no body; a body longer than maxBody is left out.",
      kind: "sequence",
      output: "{ at, message }[]",
      symbol: "PatchBroadcaster",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = { ...tuningFrom(null), PATCH_BROADCAST_MAX: i.maxBody as number, PATCH_BROADCAST_MIN_MS: i.minMs as number };
        const sent: { at: number; message: PatchMessage }[] = [];
        const broadcaster = new PatchBroadcaster((message) => sent.push({ at: now(), message }), () => tuning, new TokenBucket(6, 10, 0), clock);
        for (const entry of i.stored as { at: number; body: string | null; seq: number }[]) {
          advanceTo(entry.at);
          broadcaster.stored(entry.seq, entry.body);
        }
        advanceTo(i.until as number);
        return sent;
      },
    },
  }),
];
