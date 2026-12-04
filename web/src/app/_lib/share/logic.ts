// SPDX-License-Identifier: AGPL-3.0-or-later

import { INK_PALETTE } from "../tokens.generated";

/**
 * The pure rules of sharing (spec/collaboration.md §1, §2): addresses, the
 * item links, roles and share roots computed from member rows, the Shared
 * with me order and marks, and what "Duplicate to my boards" copies. No I/O.
 * The logic vectors in fixtures/logic/share/ (and presence/) pin every
 * function here for the iPad.
 */

export type ShareRole = "editor" | "viewer";
export type NodeRole = "owner" | ShareRole;
export type ItemKind = "canvas" | "folder";

// ── Addresses (§1.3) ────────────────────────────────────────────────────

export const EMAIL_MAX = 254;

const EMAIL_SHAPE = /^[^@\s\p{Cc}]+@[^@\s\p{Cc}]+\.[^@\s\p{Cc}.][^@\s\p{Cc}]*$/u;

/**
 * The address as the server compares it: Unicode NFC, white space trimmed,
 * lower case; no rewriting of dots or `+tags`. Null when it is not an
 * address: exactly one `@`, a non-empty local part, a domain with a dot, no
 * white space or control characters inside, at most 254 characters, no
 * `@.` or `..` (the same test as the SQL `normalise_email`).
 */
export function normaliseEmail(input: string): string | null {
  const email = input.normalize("NFC").replace(/^\s+|\s+$/gu, "").toLowerCase();
  if (!EMAIL_SHAPE.test(email) || [...email].length > EMAIL_MAX) return null;
  if (email.includes("@.") || email.includes("..")) return null;
  return email;
}

// ── Item links (§1.2, §1.8) ─────────────────────────────────────────────

export type ItemLink = {
  id: string;
  /** The link key from `#k=`, or null without one (or with a malformed one). */
  key: string | null;
  kind: ItemKind;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
/** 16 bytes as unpadded base64url. */
export const LINK_KEY = /^[A-Za-z0-9_-]{22}$/;

/** A board's or folder's URL, with the key in the fragment when given. */
export function itemUrl(origin: string, link: ItemLink): string {
  const base = origin.replace(/\/+$/, "");
  const path = link.kind === "canvas" ? `/c/${link.id}` : `/app?folder=${link.id}`;
  return `${base}${path}${link.key ? `#k=${link.key}` : ""}`;
}

/**
 * Read a board URL (`/c/<uuid>`) or a folder URL (`/app?folder=<uuid>`),
 * with or without `#k=<key>`. Ids are compared lower-case; any other path,
 * or an id that is not a uuid, is not an item link (null). A key that is not
 * 22 base64url characters is dropped (key null): the server would refuse it.
 */
export function parseItemUrl(href: string): ItemLink | null {
  let url: URL;
  try {
    url = new URL(href, "https://app.invalid");
  } catch {
    return null;
  }
  let kind: ItemKind;
  let raw: string | null;
  const board = /^\/c\/([^/]+)\/?$/.exec(url.pathname);
  if (board) {
    kind = "canvas";
    try {
      raw = decodeURIComponent(board[1]);
    } catch {
      return null;
    }
  } else if (url.pathname === "/app" || url.pathname === "/app/") {
    kind = "folder";
    raw = url.searchParams.get("folder");
  } else {
    return null;
  }
  const id = (raw ?? "").toLowerCase();
  if (!UUID.test(id)) return null;
  const fragment = new URLSearchParams(url.hash.replace(/^#/, ""));
  const key = fragment.get("k");
  return { id, key: key !== null && LINK_KEY.test(key) ? key : null, kind };
}

// ── Roles from member rows (§2.6) ───────────────────────────────────────

export type TreeNode = { deleted: boolean; id: string; ownerId: string; parentId: string | null };
export type MemberRow = { nodeId: string; role: ShareRole; source: "email" | "link"; userId: string };

/** `S(n)`: the node's folders from the top, then the node; [] for an unknown node. */
export function scopeOf(nodes: Map<string, TreeNode>, id: string): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  for (let at: string | null = id; at && !seen.has(at); at = nodes.get(at)?.parentId ?? null) {
    if (!nodes.has(at)) break;
    seen.add(at);
    out.unshift(at);
  }
  return out;
}

const rank = (role: ShareRole | null) => (role === "editor" ? 2 : role === "viewer" ? 1 : 0);

/**
 * The caller's role on a node and where it comes from (`node_role`,
 * `board_access.shareRoot`): `owner` for the node's owner (also in the
 * Trash); otherwise, unless the node is deleted, the highest role among the
 * user's rows on the node or a folder above it, counting only rows on nodes
 * that are not deleted; `shareRoot` is the nearest such node, the node itself
 * first. Null role when there is no access.
 */
export function effectiveRole(input: {
  members: MemberRow[];
  node: string;
  nodes: TreeNode[];
  user: string;
}): { role: NodeRole | null; shareRoot: string | null } {
  const nodes = new Map(input.nodes.map((node) => [node.id, node]));
  const node = nodes.get(input.node);
  if (!node) return { role: null, shareRoot: null };
  if (node.ownerId === input.user) return { role: "owner", shareRoot: null };
  if (node.deleted) return { role: null, shareRoot: null };
  const scope = scopeOf(nodes, input.node);
  let role: ShareRole | null = null;
  let shareRoot: string | null = null;
  let nearest = -1;
  for (const row of input.members) {
    if (row.userId !== input.user) continue;
    const at = scope.indexOf(row.nodeId);
    if (at < 0 || nodes.get(row.nodeId)?.deleted) continue;
    if (rank(row.role) > rank(role)) role = row.role;
    if (at > nearest) {
      nearest = at;
      shareRoot = row.nodeId;
    }
  }
  return { role, shareRoot };
}

/**
 * The Shared with me entries (`shared_with_me()`): nodes with a row of the
 * user, not deleted, not the user's own, and with no row of the user on a
 * (not deleted) folder above them. Each with its effective role; sorted by
 * node id.
 */
export function shareRoots(input: {
  members: MemberRow[];
  nodes: TreeNode[];
  user: string;
}): { nodeId: string; role: ShareRole }[] {
  const nodes = new Map(input.nodes.map((node) => [node.id, node]));
  const mine = new Set(
    input.members.filter((row) => row.userId === input.user && nodes.get(row.nodeId)?.deleted === false).map((row) => row.nodeId)
  );
  const out: { nodeId: string; role: ShareRole }[] = [];
  for (const id of mine) {
    const node = nodes.get(id)!;
    if (node.ownerId === input.user) continue;
    const above = scopeOf(nodes, id).slice(0, -1);
    if (above.some((folder) => mine.has(folder))) continue;
    const { role } = effectiveRole({ ...input, node: id });
    if (role === "editor" || role === "viewer") out.push({ nodeId: id, role });
  }
  return out.sort((a, b) => (a.nodeId < b.nodeId ? -1 : a.nodeId > b.nodeId ? 1 : 0));
}

// ── The Shared with me page (§1.9) ──────────────────────────────────────

export type SharedSort = "lastOpened" | "dateShared";

export type SortableShare = {
  /** ISO time of the member's last open, null when never opened. */
  lastOpenedAt: string | null;
  nodeId: string;
  /** ISO time the share was made (the member row's `created_at`). */
  sharedAt: string;
};

const time = (iso: string | null) => (iso === null ? null : Date.parse(iso));

/**
 * The page's order. Last opened: newest `lastOpenedAt` first, never opened
 * after every opened one, ties by date shared (newest first). Date shared:
 * newest `sharedAt` first. Remaining ties by node id, ascending.
 */
export function sortShared<T extends SortableShare>(entries: readonly T[], mode: SharedSort): T[] {
  const byId = (a: T, b: T) => (a.nodeId < b.nodeId ? -1 : a.nodeId > b.nodeId ? 1 : 0);
  const shared = (a: T, b: T) => (time(b.sharedAt) ?? 0) - (time(a.sharedAt) ?? 0);
  return [...entries].sort((a, b) => {
    if (mode === "lastOpened") {
      const x = time(a.lastOpenedAt);
      const y = time(b.lastOpenedAt);
      if (x === null && y !== null) return 1;
      if (x !== null && y === null) return -1;
      if (x !== null && y !== null && x !== y) return y - x;
    }
    return shared(a, b) || byId(a, b);
  });
}

export type ShareMark = "new" | "paused" | "notSaved";

/** A card's marks, in this order: New (never opened), Paused (the owner's Plus ended), Not saved (set-aside edits here). */
export function shareMarks(entry: { openedAt: string | null; setAside: boolean; state: "ok" | "paused" }): ShareMark[] {
  const marks: ShareMark[] = [];
  if (entry.openedAt === null) marks.push("new");
  if (entry.state === "paused") marks.push("paused");
  if (entry.setAside) marks.push("notSaved");
  return marks;
}

// ── Duplicate to my boards (§1.8, §3.3) ─────────────────────────────────

export type DuplicateNode = { id: string; kind: ItemKind; parentId: string | null; sortOrder: number };

/**
 * What "Duplicate to my boards" copies from `root` (a board, or a folder and
 * everything in it) and whether the member's plan has room: the ids in copy
 * order (the root, then depth first, each folder's folders before its
 * boards, each by sort order then id), the number of boards, and `copy` or
 * `paywall` (the boards would take the member past `maxCanvases`; null is
 * unlimited, and so is a plan without limits).
 */
export function duplicatePlan(input: {
  limited: boolean;
  maxCanvases: number | null;
  nodes: DuplicateNode[];
  root: string;
  usedCanvases: number;
}): { action: "copy" | "paywall"; canvases: number; order: string[] } {
  const children = new Map<string | null, DuplicateNode[]>();
  for (const node of input.nodes) {
    const list = children.get(node.parentId) ?? [];
    list.push(node);
    children.set(node.parentId, list);
  }
  const ordered = (list: DuplicateNode[]) =>
    [...list].sort((a, b) => {
      if (a.kind !== b.kind) return a.kind === "folder" ? -1 : 1;
      return a.sortOrder - b.sortOrder || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
    });
  const order: string[] = [];
  let canvases = 0;
  const root = input.nodes.find((node) => node.id === input.root);
  const visit = (node: DuplicateNode) => {
    if (order.includes(node.id)) return;
    order.push(node.id);
    if (node.kind === "canvas") canvases += 1;
    else for (const child of ordered(children.get(node.id) ?? [])) visit(child);
  };
  if (root) visit(root);
  const room = !input.limited || input.maxCanvases === null || input.usedCanvases + canvases <= input.maxCanvases;
  return { action: room ? "copy" : "paywall", canvases, order };
}

// ── Identity shown to others (§2.1) ─────────────────────────────────────

/** The eight presence colours until `collab.colours` exists: the first ink colours that are not black or white. */
export const PRESENCE_COLOURS: readonly string[] = INK_PALETTE.filter(
  (hex) => !/^#(?:fff(?:fff)?|000(?:000)?)$/i.test(hex)
).slice(0, 8);

/** FNV-1a, 32 bits, over the UTF-8 bytes. */
export function fnv1a32(text: string): number {
  let hash = 0x811c9dc5;
  for (const byte of new TextEncoder().encode(text)) {
    hash ^= byte;
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash >>> 0;
}

/** The colour offered first: `fnv1a32(userId as lower-case text) mod 8`. */
export function defaultColour(userId: string): number {
  return fnv1a32(userId.toLowerCase()) % 8;
}

const firstGrapheme = (word: string): string => {
  const Segmenter = (Intl as unknown as { Segmenter?: new (locale?: string, options?: object) => { segment(text: string): Iterable<{ segment: string }> } }).Segmenter;
  if (Segmenter) {
    for (const { segment } of new Segmenter(undefined, { granularity: "grapheme" }).segment(word)) return segment;
    return "";
  }
  return [...word][0] ?? "";
};

/**
 * Initials: the first grapheme of the first word and, with two or more
 * words, of the last word, upper-cased (root locale). Words are separated
 * by Unicode white space. "Anna Lind" → "AL", "anna" → "A", "Åsa-Britt Ek" → "ÅE".
 */
export function initials(name: string): string {
  const words = name.split(/\s+/u).filter(Boolean);
  if (words.length === 0) return "";
  const first = firstGrapheme(words[0]);
  const last = words.length > 1 ? firstGrapheme(words[words.length - 1]) : "";
  return (first + last).toUpperCase();
}

/** A display name as saved: trimmed; null when empty, too long (40) or with control characters. */
export function cleanDisplayName(input: string): string | null {
  const name = input.trim();
  if ([...name].length < 1 || [...name].length > 40 || /\p{Cc}/u.test(name)) return null;
  return name;
}

// ── The live set of a board (§2.9) ──────────────────────────────────────

export type DatedMember = { createdAt: string; nodeId: string; userId: string };

/**
 * The live set (the SQL `in_live_set`): the owner, then the first `max`
 * other people of the board's effective people. A person counts once, at
 * their nearest node of `scope` (the board's folders from the top, then the
 * board) with their earliest row there; people are ordered nearest node
 * first (the board's own members, then each folder above, nearest first),
 * then by `createdAt`, then by user id. Rows on deleted nodes or outside
 * the scope do not count. `max` null: everyone.
 */
export function liveSet(input: { deleted?: string[]; max: number | null; members: DatedMember[]; owner: string; scope: string[] }): string[] {
  const deleted = new Set(input.deleted ?? []);
  const best = new Map<string, { at: number; createdAt: string; userId: string }>();
  for (const row of input.members) {
    const at = input.scope.indexOf(row.nodeId);
    if (at < 0 || deleted.has(row.nodeId) || row.userId === input.owner) continue;
    const seen = best.get(row.userId);
    if (!seen || at > seen.at || (at === seen.at && Date.parse(row.createdAt) < Date.parse(seen.createdAt))) {
      best.set(row.userId, { at, createdAt: row.createdAt, userId: row.userId });
    }
  }
  const ordered = [...best.values()]
    .sort((a, b) => b.at - a.at || Date.parse(a.createdAt) - Date.parse(b.createdAt) || (a.userId < b.userId ? -1 : a.userId > b.userId ? 1 : 0))
    .map((entry) => entry.userId);
  return [input.owner, ...(input.max === null ? ordered : ordered.slice(0, Math.max(0, input.max)))];
}

// ── General access changes (§1.2, §2.10) ────────────────────────────────

export type NodeMember = { role: ShareRole; source: "email" | "link"; userId: string };

/**
 * `set_link_access` on one node's members: Restricted removes every
 * link-source member; a link role sets every link-source member to it.
 * Email-source members never change. Epochs rotate when anyone lost access
 * or was downgraded (editor → viewer).
 */
export function generalAccessChange(input: {
  members: NodeMember[];
  mode: "restricted" | "link";
  role: ShareRole;
}): { members: NodeMember[]; rotate: boolean } {
  let lost = 0;
  let down = 0;
  const members: NodeMember[] = [];
  for (const member of input.members) {
    if (member.source !== "link") members.push(member);
    else if (input.mode === "restricted") lost += 1;
    else {
      if (member.role !== input.role && input.role === "viewer") down += 1;
      members.push({ ...member, role: input.role });
    }
  }
  return { members, rotate: lost > 0 || down > 0 };
}

// ── The member guard (§2.7) ─────────────────────────────────────────────

/** A member's proposed library change: a new node under `parentId`, or a patch of node `id`. */
export type MemberChange =
  | { op: "insert"; ownerId: string; parentId: string | null }
  | { op: "update"; id: string; patch: { deleted?: boolean; name?: string; parent_id?: string | null; sort_order?: number; [column: string]: unknown } };

/** The columns a member may change (with the trigger-maintained ones). */
const MEMBER_COLUMNS = new Set(["name", "sort_order", "parent_id", "deleted", "updated_at", "deleted_at", "ancestors"]);

/**
 * What `library_nodes_member_guard` answers for `user`'s change: `allowed`
 * (the guard lets it through), `rls` (the user has no role there: left to
 * row-level security, which refuses it), or the refusal `owner_only` /
 * `sharing_paused` (PT403). `sharingActive` is the tree owner's
 * `sharing_active`. Rows on deleted nodes give no role.
 */
export function memberGuard(input: {
  change: MemberChange;
  members: MemberRow[];
  nodes: TreeNode[];
  sharingActive: boolean;
  user: string;
}): "allowed" | "rls" | "owner_only" | "sharing_paused" {
  const nodes = new Map(input.nodes.map((node) => [node.id, node]));
  const roleIn = (scope: string[]): ShareRole | null => {
    let role: ShareRole | null = null;
    for (const row of input.members) {
      if (row.userId !== input.user || !scope.includes(row.nodeId) || nodes.get(row.nodeId)?.deleted !== false) continue;
      if (rank(row.role) > rank(role)) role = row.role;
    }
    return role;
  };
  const canEditNode = (id: string) => {
    const node = nodes.get(id);
    if (!node) return false;
    if (node.ownerId === input.user) return true;
    return !node.deleted && roleIn(scopeOf(nodes, id)) === "editor" && input.sharingActive;
  };
  const change = input.change;

  if (change.op === "insert") {
    if (change.ownerId === input.user || change.parentId === null) return "allowed";
    const parent = nodes.get(change.parentId);
    if (!parent || parent.ownerId === input.user || parent.deleted) return "allowed";
    const role = roleIn(scopeOf(nodes, parent.id));
    if (role === "editor" && !input.sharingActive) return "sharing_paused";
    if (role === "viewer") return "owner_only";
    return role === null ? "rls" : "allowed";
  }

  const node = nodes.get(change.id);
  if (!node) return "rls";
  if (node.ownerId === input.user) return "allowed";
  const scope = scopeOf(nodes, node.id);
  if (roleIn(scope.slice(0, -1)) !== "editor") return roleIn(scope) === null ? "rls" : "owner_only";
  if (!input.sharingActive) return "sharing_paused";
  const patch = change.patch;
  if (Object.keys(patch).some((column) => !MEMBER_COLUMNS.has(column)) || (node.deleted && patch.deleted === false)) return "owner_only";
  const parent = node.parentId ? nodes.get(node.parentId) : undefined;
  if (parent?.deleted) {
    const others = Object.keys(patch).filter((column) => !["deleted", "updated_at", "deleted_at", "ancestors"].includes(column));
    if (others.length > 0 || (patch.deleted ?? node.deleted) !== true) return "owner_only";
  }
  if ("parent_id" in patch && patch.parent_id !== node.parentId && (patch.parent_id == null || !canEditNode(patch.parent_id))) return "owner_only";
  return "allowed";
}
