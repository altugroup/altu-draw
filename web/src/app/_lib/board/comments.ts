// SPDX-License-Identifier: AGPL-3.0-or-later

import { byCreation, isTombstone } from "../codec/records";
import type { BoardRecord, LiveRecord, Tombstone } from "../codec/types";
import type { Point } from "./types";

/**
 * Comment pins (spec/collaboration.md §7.6, spec/board-format.md §6.5).
 *
 * Every comment is its own board item of kind 5: a root carries the pin's
 * anchor, a reply names its root. Under per-item last writer wins, replies
 * written at the same moment are separate items, so none is ever lost.
 * Comments are not in the engine's lists: no undo, eraser, selection,
 * export or copy ever sees them. Vectors: `fixtures/logic/comments/`.
 */

export type BoardComment = {
  /** The pinned board point (a root); null on a reply. */
  anchor: Point | null;
  /** Ms since the Unix epoch on the author's device, when first written. */
  at: number;
  /** The writer's author token on this board (a lower-case uuid, never an account id; §7.6.2), or "" for none. */
  author: string;
  edited: boolean;
  id: string;
  /** The thread is resolved; always false on a reply. */
  resolved: boolean;
  /** A reply's root id; null on a root. */
  root: string | null;
  text: string;
};

export type CommentRecord = LiveRecord & { d: BoardComment; k: "comment" };

export const isCommentRecord = (record: BoardRecord | undefined): record is CommentRecord =>
  record !== undefined && !isTombstone(record) && record.k === "comment";

/** The most characters (Unicode scalar values) a comment holds (§7.6.4). */
export const COMMENT_MAX_CHARS = 2000;

/** The text stored for what was typed: trimmed, 1 … 2000 characters; null when not allowed. */
export function validText(text: string): string | null {
  const trimmed = text.trim();
  const length = [...trimmed].length;
  return length >= 1 && length <= COMMENT_MAX_CHARS ? trimmed : null;
}

/** How many characters over the limit (0 when within). */
export function charsOver(text: string): number {
  return Math.max(0, [...text.trim()].length - COMMENT_MAX_CHARS);
}

export type Thread = {
  replies: CommentRecord[];
  resolved: boolean;
  root: CommentRecord;
};

/** `(at, oc, op, id)`: wall clock first, the creation stamp breaks ties. */
function byTime(a: CommentRecord, b: CommentRecord): number {
  if (a.d.at !== b.d.at) return a.d.at < b.d.at ? -1 : 1;
  return byCreation(a, b);
}

/**
 * The threads of a board (§7.6.3): one per live root, its live replies in
 * time order; threads by the root's time; orphan replies (root missing,
 * deleted or not a root) left out.
 */
export function threadsOf(records: Iterable<BoardRecord>): Thread[] {
  const roots = new Map<string, CommentRecord>();
  const replies: CommentRecord[] = [];
  for (const record of records) {
    if (!isCommentRecord(record)) continue;
    if (record.d.root === null && record.d.anchor) roots.set(record.id, record);
    else if (record.d.root !== null) replies.push(record);
  }
  const byRoot = new Map<string, CommentRecord[]>();
  for (const reply of replies) {
    if (!roots.has(reply.d.root!)) continue;
    const list = byRoot.get(reply.d.root!) ?? [];
    list.push(reply);
    byRoot.set(reply.d.root!, list);
  }
  return [...roots.values()].sort(byTime).map((root) => ({
    replies: (byRoot.get(root.id) ?? []).sort(byTime),
    resolved: root.d.resolved,
    root,
  }));
}

export type CommentAction = "add" | "reply" | "resolve" | "edit" | "delete";

/**
 * Who may do what (§7.6.4). `writable`: this device may change the board
 * now. `author`: the comment's author token ("" for none); `self`: this
 * device's own author token on the board (null: none yet, or signed out); `owner`: whether this account owns the board;
 * `shared`: whether anyone else is on the board. `delete` of a root is
 * Delete thread.
 */
export function commentAllowed(input: {
  action: CommentAction;
  author?: string;
  owner: boolean;
  self: string | null;
  shared: boolean;
  writable: boolean;
}): boolean {
  if (!input.writable) return false;
  if (input.action === "add" || input.action === "reply" || input.action === "resolve") return true;
  const own = input.author !== undefined && (input.author === "" ? !input.shared : input.self !== null && input.author === input.self);
  if (input.action === "edit") return own;
  return own || input.owner;
}

/** Deleting a thread: the root's tombstone and every live reply to it (§7.6.1), ids in the order written. */
export function threadIds(rootId: string, records: Iterable<BoardRecord>): string[] {
  const out = [rootId];
  for (const record of records) {
    if (isCommentRecord(record) && record.d.root === rootId && record.id !== rootId) out.push(record.id);
  }
  return [out[0], ...out.slice(1).sort()];
}

export type CommentTombstone = Tombstone;

/** The name shown for an author (§7.6.2). */
export function authorName(
  author: string,
  context: { self: string | null; selfName: string | null; shared: boolean; people: ReadonlyMap<string, { name: string }> }
): { kind: "self" | "person" | "former"; name: string | null } {
  if (author !== "" && author === context.self) return { kind: "self", name: context.selfName };
  if (author === "" && !context.shared) return { kind: "self", name: context.selfName };
  const person = author === "" ? undefined : context.people.get(author);
  if (person) return { kind: "person", name: person.name };
  return { kind: "former", name: null };
}
