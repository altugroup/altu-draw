// SPDX-License-Identifier: AGPL-3.0-or-later

import { isNewer } from "../sync/lww";
import type {
  BoardRecord,
  CodecBackground,
  CodecComment,
  CodecContent,
  CodecImage,
  CodecItem,
  CodecStroke,
  CodecText,
  LiveRecord,
  RecordSet,
  Tombstone,
} from "./types";

/**
 * Last-writer-wins merging of what the codec carries (docs/PLAN.md §5 "How
 * data moves"): a board is a map from item id to its newest record, live or
 * tombstone. A snapshot is that whole map; a patch is a part of it; opening
 * a board is `mergeAll(snapshot, patches)`. Pure.
 */

/** Item id → the newest record known for it. */
export type RecordMap = Map<string, BoardRecord>;

export const isTombstone = (record: BoardRecord): record is Tombstone => (record as Tombstone).x === 1;

/**
 * Take records in. A record replaces what the map holds for its id only when
 * its (c, p) stamp is newer, so the result does not depend on the order
 * patches arrive in, and applying one twice changes nothing. Returns the
 * records that won.
 */
export function mergeRecords(map: RecordMap, incoming: Iterable<BoardRecord>): BoardRecord[] {
  const won: BoardRecord[] = [];
  for (const record of incoming) {
    const existing = map.get(record.id);
    if (existing && !isNewer(record, existing)) continue;
    map.set(record.id, record);
    won.push(record);
  }
  return won;
}

export const recordsOf = (set: RecordSet): BoardRecord[] => [...set.records, ...set.tombstones];

const compare = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);

/** Paint order: creation clock, then creating device, then id. */
export const byCreation = (a: LiveRecord, b: LiveRecord) => a.oc - b.oc || compare(a.op, b.op) || compare(a.id, b.id);

const byDeletion = (a: Tombstone, b: Tombstone) => a.c - b.c || compare(a.p, b.p) || compare(a.id, b.id);

/** The map as a record set in canonical order (what a snapshot holds). */
export function toRecordSet(map: RecordMap): RecordSet {
  const records: LiveRecord[] = [];
  const tombstones: Tombstone[] = [];
  for (const record of map.values()) {
    if (isTombstone(record)) tombstones.push(record);
    else records.push(record);
  }
  return { records: records.sort(byCreation), tombstones: tombstones.sort(byDeletion) };
}

export function toRecordMap(set: RecordSet): RecordMap {
  const map: RecordMap = new Map();
  mergeRecords(map, recordsOf(set));
  return map;
}

/**
 * The board after a snapshot (or none) and any number of patches, in any
 * order. Tombstones are kept: a snapshot must carry them, or a device that
 * was offline could bring a deleted item back.
 */
export function mergeAll(snapshot: RecordSet | null, patches: Iterable<RecordSet>): RecordSet {
  const map: RecordMap = snapshot ? toRecordMap(snapshot) : new Map();
  for (const patch of patches) mergeRecords(map, recordsOf(patch));
  return toRecordSet(map);
}

/** The highest clock in the set: a device's Lamport clock starts above it. */
export function maxClock(set: RecordSet): number {
  let clock = 0;
  for (const record of set.records) clock = Math.max(clock, record.c, record.oc);
  for (const tombstone of set.tombstones) clock = Math.max(clock, tombstone.c);
  return clock;
}

/** Items → the engine's three lists, each in the order given. */
export function contentOfItems(
  items: Iterable<CodecItem>
): CodecContent & { background?: CodecBackground; comments: CodecComment[]; unknown: Extract<CodecItem, { k: "unknown" }>[] } {
  const content: CodecContent & { background?: CodecBackground; comments: CodecComment[]; unknown: Extract<CodecItem, { k: "unknown" }>[] } = {
    comments: [] as CodecComment[],
    images: [] as CodecImage[],
    strokes: [] as CodecStroke[],
    texts: [] as CodecText[],
    unknown: [] as Extract<CodecItem, { k: "unknown" }>[],
  };
  for (const item of items) {
    if (item.k === "stroke") content.strokes.push(item.d);
    else if (item.k === "text") content.texts.push(item.d);
    else if (item.k === "image") content.images.push(item.d);
    else if (item.k === "background") content.background = item.d;
    else if (item.k === "comment") content.comments.push(item.d);
    else content.unknown.push(item);
  }
  return content;
}

/** The engine's three lists → items: strokes, then texts, then images. */
export function itemsOfContent(content: CodecContent): CodecItem[] {
  return [
    ...content.strokes.map((d): CodecItem => ({ d, id: d.id, k: "stroke" })),
    ...content.texts.map((d): CodecItem => ({ d, id: d.id, k: "text" })),
    ...content.images.map((d): CodecItem => ({ d, id: d.id, k: "image" })),
  ];
}

/** What is on the board, each list in paint order. */
export const boardOfRecords = (set: RecordSet) => contentOfItems([...set.records].sort(byCreation));

/**
 * Stamps for content that has none (a board from before sync metadata, a
 * new board from a template): `device` wrote every item once, strokes then
 * texts then images, with clocks `firstClock`, `firstClock + 1`, …
 */
export function stampContent(content: CodecContent, device: string, firstClock = 1): LiveRecord[] {
  return itemsOfContent(content).map((item, index) => ({
    ...item,
    c: firstClock + index,
    oc: firstClock + index,
    op: device,
    p: device,
  }));
}
