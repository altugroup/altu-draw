// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  BOARD_COLLECTIONS,
  emptyBoard,
  type Board,
  type BoardItem,
  type CollectionKey,
  type ItemKind,
} from "../board/types";
import { boardOfRecords, byCreation, isTombstone, toRecordSet } from "../codec/records";
import type { BoardRecord, LiveRecord, RecordSet, Tombstone } from "../codec/types";
import { isNewer } from "./lww";

export type { BoardRecord, LiveRecord, Tombstone } from "../codec/types";

/**
 * One device's copy of a board as last-writer-wins records
 * (spec/board-format.md §1.2, §9).
 *
 * Every item on the board (a stroke, a text box, an image) is a record keyed
 * by its id and stamped with a Lamport clock plus the device that last wrote
 * it. Two devices converge by keeping, per item, the record with the higher
 * stamp. A deleted item is a tombstone — its id and the stamp of the
 * deletion, nothing else — so a device that was offline cannot bring it back.
 *
 * A record also keeps the stamp it was *created* with (`oc`/`op`): the
 * item's place in the paint order, so a stroke drawn on one device lands
 * between the same neighbours on the other.
 *
 * Records of a kind this version does not know, and bytes a newer version
 * appended to an item (`extra`), are kept and written back untouched.
 */

type ListKey = CollectionKey;

const KINDS = BOARD_COLLECTIONS;

const listOf = (kind: ItemKind): ListKey => KINDS.find((entry) => entry.kind === kind)!.list;

/** Elements are plain JSON (a stroke's geometry nests points). */
function cloneElement<T extends BoardItem>(element: T): T {
  return structuredClone(element);
}

/** Structural equality for JSON values. */
function jsonEqual(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (typeof a !== "object" || typeof b !== "object" || !a || !b) {
    return false;
  }
  if (Array.isArray(a)) {
    if (!Array.isArray(b) || a.length !== b.length) return false;
    for (let index = 0; index < a.length; index += 1) {
      if (!jsonEqual(a[index], b[index])) return false;
    }
    return true;
  }
  const aRecord = a as Record<string, unknown>;
  const bRecord = b as Record<string, unknown>;
  const aKeys = Object.keys(aRecord).filter((key) => aRecord[key] !== undefined);
  const bKeys = Object.keys(bRecord).filter((key) => bRecord[key] !== undefined);
  if (aKeys.length !== bKeys.length) return false;
  return aKeys.every((key) => jsonEqual(aRecord[key], bRecord[key]));
}

/** What a tombstone no longer says about the item it replaced. */
type Origin = { extra?: Uint8Array; oc: number; op: string };

export class BoardReplica {
  clock = 0;
  /** Item id → its newest record, live or tombstone. */
  readonly records = new Map<string, BoardRecord>();

  readonly device: string;

  /**
   * Where items deleted during this session sat in the paint order (and
   * their `extra` bytes), so an undo puts them back as the same item. Not
   * stored: after a reload there is no undo history to bring one back.
   */
  private readonly origins = new Map<string, Origin>();

  constructor(device: string) {
    this.device = device;
  }

  /** A replica holding `set` (a decoded snapshot, or the merged board). */
  static restore(device: string, set: RecordSet | null, clock = 0): BoardReplica {
    const replica = new BoardReplica(device);
    replica.clock = clock;
    if (set) replica.merge([...set.records, ...set.tombstones]);
    return replica;
  }

  /** Everything this replica holds, in canonical order (a snapshot). */
  toRecordSet(): RecordSet {
    return toRecordSet(this.records);
  }

  /** The board the records describe, each list in paint order. */
  board(): Board {
    const { images, strokes, texts } = boardOfRecords(this.toRecordSet());
    return { ...emptyBoard(), images, strokes, texts };
  }

  /** Fold the local board in. Returns the records that changed, to send. */
  commit(board: Board): BoardRecord[] {
    const changed: BoardRecord[] = [];
    const seen = new Set<string>();

    for (const { kind, list } of KINDS) {
      for (const element of board[list] as BoardItem[]) {
        seen.add(element.id);
        const existing = this.records.get(element.id);
        const live = existing && !isTombstone(existing) ? existing : null;
        if (live && live.k !== "unknown" && jsonEqual(live.d, element)) {
          continue;
        }
        const clock = ++this.clock;
        // A deleted item drawn again (undo) keeps its place and extra bytes.
        const origin: Origin | undefined = live
          ? { extra: live.k === "unknown" ? undefined : live.extra, oc: live.oc, op: live.op }
          : this.origins.get(element.id);
        const record = {
          c: clock,
          d: cloneElement(element),
          ...(origin?.extra ? { extra: origin.extra } : {}),
          id: element.id,
          k: kind,
          oc: origin?.oc ?? clock,
          op: origin?.op ?? this.device,
          p: this.device,
        } as LiveRecord;
        this.origins.delete(element.id);
        this.records.set(element.id, record);
        changed.push(record);
      }
    }

    for (const [id, record] of this.records) {
      // A kind this version cannot show is not on the board to begin with.
      if (isTombstone(record) || record.k === "unknown" || seen.has(id)) continue;
      this.origins.set(id, { extra: record.extra, oc: record.oc, op: record.op });
      const tombstone: Tombstone = { c: ++this.clock, id, p: this.device, x: 1 };
      this.records.set(id, tombstone);
      changed.push(tombstone);
    }

    return changed;
  }

  /** Take in records from the server. Returns the ones that won and must be
   *  applied to the board. */
  merge(incoming: Iterable<BoardRecord>): BoardRecord[] {
    const won: BoardRecord[] = [];
    for (const record of incoming) {
      this.clock = Math.max(this.clock, record.c, isTombstone(record) ? 0 : record.oc);
      const existing = this.records.get(record.id);
      if (existing && !isNewer(record, existing)) continue;
      if (existing && !isTombstone(existing) && isTombstone(record) && existing.k !== "unknown") {
        this.origins.set(record.id, { extra: existing.extra, oc: existing.oc, op: existing.op });
      }
      this.records.set(record.id, record);
      won.push(record);
    }
    return won;
  }

  /**
   * Apply won records to a board.
   *
   * `current` is the live board: every winning item goes in. Undo history
   * is rebased with `current = false`, which only *inserts* items another
   * device created — so undoing back past the moment you drew a stroke still
   * removes it, while undo never takes away another device's work.
   */
  applyTo(board: Board, won: BoardRecord[], current: boolean): Board {
    if (won.length === 0) return board;
    const next: Board = {
      images: board.images,
      strokes: board.strokes,
      texts: board.texts,
      version: board.version,
    };
    const touched = new Set<ListKey>();
    const own = (listKey: ListKey) => {
      if (!touched.has(listKey)) {
        next[listKey] = [...next[listKey]] as never;
        touched.add(listKey);
      }
      return next[listKey] as BoardItem[];
    };

    for (const record of won) {
      if (isTombstone(record)) {
        // A tombstone names only the id: look in every list.
        for (const { list: listKey } of KINDS) {
          const index = (next[listKey] as BoardItem[]).findIndex((element) => element.id === record.id);
          if (index >= 0) own(listKey).splice(index, 1);
        }
        continue;
      }
      if (record.k === "unknown") continue;
      const list = own(listOf(record.k));
      const index = list.findIndex((element) => element.id === record.id);
      if (index >= 0) {
        list[index] = cloneElement(record.d);
        continue;
      }
      if (!current && record.op === this.device) continue;

      // Insert before the first item created after this one.
      const at = list.findIndex((element) => {
        const other = this.records.get(element.id);
        return other && !isTombstone(other) ? byCreation(record, other) < 0 : false;
      });
      if (at < 0) list.push(cloneElement(record.d));
      else list.splice(at, 0, cloneElement(record.d));
    }

    return next;
  }
}
