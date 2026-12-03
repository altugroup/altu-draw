// SPDX-License-Identifier: AGPL-3.0-or-later

import { fromHex, toHex } from "../../app/_lib/codec";
import type { CodecItem, DecodedMessage, LiveRecord, RecordSet, Tombstone } from "../../app/_lib/codec";

/**
 * The codec's model as plain JSON, for the vector files: byte strings
 * (`extra`, `raw`) are lower-case hex; everything else is as it is.
 */

type Json = Record<string, unknown>;

export function itemToJson(item: CodecItem): Json {
  if (item.k === "unknown") return { id: item.id, k: item.k, kind: item.kind, raw: toHex(item.raw) };
  return { d: item.d, id: item.id, k: item.k, ...(item.extra ? { extra: toHex(item.extra) } : {}) };
}

export function itemFromJson(json: Json): CodecItem {
  const hex = (value: unknown) => fromHex(String(value))!;
  if (json.k === "unknown") return { id: String(json.id), k: "unknown", kind: Number(json.kind), raw: hex(json.raw) };
  const item = { d: json.d, id: json.id, k: json.k } as CodecItem & { extra?: Uint8Array };
  if (json.extra !== undefined) item.extra = hex(json.extra);
  return item;
}

const stamps = ({ c, oc, op, p }: LiveRecord) => ({ c, oc, op, p });

export const recordToJson = (record: LiveRecord): Json => ({ ...itemToJson(record), ...stamps(record) });

export const recordFromJson = (json: Json): LiveRecord =>
  ({ ...itemFromJson(json), c: json.c, oc: json.oc, op: json.op, p: json.p }) as LiveRecord;

export const setToJson = (set: RecordSet): Json => ({
  records: set.records.map(recordToJson),
  tombstones: set.tombstones.map(({ c, id, p }) => ({ c, id, p, x: 1 })),
});

export const setFromJson = (json: Json): RecordSet => ({
  records: (json.records as Json[]).map(recordFromJson),
  tombstones: (json.tombstones as Tombstone[]).map(({ c, id, p }) => ({ c, id, p, x: 1 })),
});

export function messageToJson(message: DecodedMessage): Json {
  if (message.kind === "content") return { items: message.items.map(itemToJson), kind: message.kind };
  return { kind: message.kind, ...setToJson(message) };
}

/** JSON text → value and back, so `undefined` fields and key order cannot differ. */
export const plain = <T>(value: T): T => JSON.parse(JSON.stringify(value)) as T;
