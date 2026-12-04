// SPDX-License-Identifier: AGPL-3.0-or-later

import { BACKGROUND_ID, type BoardBackground } from "../board/background";
import { fileExt } from "../board/files";
import { decodeSnapshot } from "../codec/message";
import { byCreation, isTombstone } from "../codec/records";
import type { LiveRecord, RecordSet } from "../codec/types";
import { createId, createItemId } from "../createId";
import { duplicatePlan, type DuplicateNode } from "../share/logic";
import type { Account } from "./account";

/**
 * "Duplicate to my boards" and "Save as copy" (spec/collaboration.md §1.8,
 * §3.3, §8.2): a shared board, or a shared folder with everything in it,
 * becomes the account's own, at the top level of its library. Each board is
 * the board as this device holds it (fetched first if it has never been
 * here), written as fresh items: new item ids, stamps from this device at
 * clock 1, 2, … in paint order; the background is copied. Pictures are
 * copied into the account's own folder.
 */

/** A board's records as fresh items of this device, in paint order; and its background. */
export function freshRecords(set: RecordSet, device: string): { background: BoardBackground | null; set: RecordSet } {
  let background: BoardBackground | null = null;
  const items: LiveRecord[] = [];
  for (const record of set.records) {
    if (isTombstone(record)) continue;
    if (record.k === "background") {
      background = { ...(record.d as BoardBackground) };
      continue;
    }
    // Items of a kind this version does not know are left out of a copy.
    // Comments stay with the board they were written on (collaboration §7.6.1).
    if (record.id === BACKGROUND_ID || record.k === "unknown" || record.k === "comment") continue;
    items.push(record);
  }
  items.sort(byCreation);
  const records = items.map((record, index): LiveRecord => {
    const id = createItemId();
    // The item carries its id too (the codec checks they match).
    const d = "d" in record && record.d && typeof record.d === "object" && "id" in record.d ? { ...record.d, id } : (record as { d?: unknown }).d;
    return { ...record, c: index + 1, d, id, oc: index + 1, op: device, p: device } as LiveRecord;
  });
  return { background, set: { records, tombstones: [] } };
}

export type DuplicateResult = { id: string; outcome: "copied" } | { outcome: "paywall" };

export async function duplicateToMine(account: Account, rootId: string, copyName: (title: string) => string): Promise<DuplicateResult> {
  const { sharing, library, boards, billing, files } = account;
  const rows = sharing.subtree(rootId);
  const entry = sharing.entry(rootId);
  const nodes: DuplicateNode[] = rows.map((row) => ({
    id: row.id,
    kind: row.kind,
    parentId: row.id === rootId ? null : row.parent_id,
    sortOrder: row.sort_order,
  }));
  if (nodes.length === 0) {
    // A board opened through a link before its row arrived: the board alone.
    nodes.push({ id: rootId, kind: entry?.kind ?? "canvas", parentId: null, sortOrder: 0 });
  }
  const names = new Map(rows.map((row) => [row.id, row.name]));
  const plan = duplicatePlan({
    limited: billing.limited,
    maxCanvases: billing.state?.limits.max_canvases ?? null,
    nodes,
    root: rootId,
    usedCanvases: library.liveCanvases(),
  });
  if (plan.action === "paywall") return { outcome: "paywall" };

  const kinds = new Map(nodes.map((node) => [node.id, node]));
  const owner = sharing.ownerOf(rootId);
  const ids = new Map<string, string>();
  for (const oldId of plan.order) {
    const node = kinds.get(oldId)!;
    const name = names.get(oldId) ?? entry?.title ?? "";
    const parent = oldId === rootId ? null : (ids.get(node.parentId ?? "") ?? null);
    const title = oldId === rootId ? copyName(name) : name;
    if (node.kind === "folder") {
      ids.set(oldId, library.create("folder", title, parent));
      continue;
    }
    const { bytes } = await boards.exportState(oldId);
    const { background, set } = freshRecords(decodeSnapshot(bytes), account.device);
    // The pictures go to this account's folder: the device needs them first.
    if (owner) {
      for (const record of set.records) {
        if (record.k === "image") await files.fetchFrom(owner, record.d.file.hash, fileExt(record.d.file.format)).catch(() => false);
      }
    }
    const id = library.create("canvas", title, parent, background);
    ids.set(oldId, id);
    await boards.importBoard(id, set, createId());
  }
  return { id: ids.get(rootId)!, outcome: "copied" };
}

/** "Save as copy" of a board with set-aside saves: the copy, then the set-aside entries go. */
export async function saveAsCopy(account: Account, boardId: string, copyName: (title: string) => string): Promise<DuplicateResult> {
  const result = await duplicateToMine(account, boardId, copyName);
  if (result.outcome === "copied") {
    const lost = account.sharing.getLost().some((entry) => entry.nodeId === boardId);
    if (lost) await account.sharing.discardLost(boardId);
    else await account.outbox.discard((entry) => entry.op.t === "patch" && entry.op.boardId === boardId && entry.failed !== undefined);
  }
  return result;
}
