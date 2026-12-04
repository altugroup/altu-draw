// SPDX-License-Identifier: AGPL-3.0-or-later

import { MAX_VARINT, Reader, toHex, Writer } from "./bytes";
import { crc32 } from "./crc32";
import { fail } from "./errors";
import { idBytes } from "./ids";
import { readItem, writeItem } from "./items";
import type { CodecItem, DecodedMessage, LiveRecord, MessageKind, RecordSet, Tombstone } from "./types";

/**
 * Messages (spec/board-format.md §7–§9): a small header, then the body.
 *
 *   "ACB"  version  kind  flags  bodyLength(varint)  crc32(u32 LE)  body
 *
 * Everything here works on the *canonical* form: flags = 0, the body stored
 * as it is. That form is what "byte for byte" means across platforms.
 * `./compress` turns it into the DEFLATE form for storage and back.
 */

export const FORMAT_VERSION = 1;
export const FLAG_DEFLATE = 0x01;
/** Largest body, uncompressed: 256 MiB. */
export const MAX_BODY_LENGTH = 268435456;

const MAGIC = [0x41, 0x43, 0x42]; // "ACB"
const KIND_CODES: Record<MessageKind, number> = { content: 3, patch: 2, snapshot: 1 };
const KIND_NAMES: (MessageKind | undefined)[] = [undefined, "snapshot", "patch", "content"];

/** Smallest encodings, used to reject absurd counts before allocating. */
const MIN_RECORD_BYTES = 14;
const MIN_TOMBSTONE_BYTES = 10;
const MIN_CONTENT_ITEM_BYTES = 10;

export type MessageHeader = {
  /** Offset of the first body byte. */
  bodyOffset: number;
  /** Length of the body once inflated. */
  bodyLength: number;
  compressed: boolean;
  crc: number;
  kind: MessageKind;
};

/** Read and check the header (spec §7). The body is not looked at. */
export function readHeader(message: Uint8Array): MessageHeader {
  if (message.length < 3 || message[0] !== MAGIC[0] || message[1] !== MAGIC[1] || message[2] !== MAGIC[2]) {
    fail("magic", "not a board message");
  }
  const reader = new Reader(message, 3);
  const version = reader.u8();
  if (version !== FORMAT_VERSION) fail("version", `format version ${version}`);
  const kind = KIND_NAMES[reader.u8()] ?? fail("kind", "unknown message kind");
  const flags = reader.u8();
  if (flags & ~FLAG_DEFLATE) fail("flags", "reserved header flag set");
  const bodyLength = reader.varint();
  if (bodyLength > MAX_BODY_LENGTH) fail("too-large", `body of ${bodyLength} bytes`);
  const crc = reader.u32();
  return { bodyLength, bodyOffset: reader.pos, compressed: flags === FLAG_DEFLATE, crc, kind };
}

/** A message around `data`: the body itself, or its DEFLATE stream. */
export function frame(kind: MessageKind, bodyLength: number, crc: number, data: Uint8Array, compressed: boolean): Uint8Array {
  const writer = new Writer();
  for (const byte of MAGIC) writer.u8(byte);
  writer.u8(FORMAT_VERSION);
  writer.u8(KIND_CODES[kind]);
  writer.u8(compressed ? FLAG_DEFLATE : 0);
  writer.varint(bodyLength);
  writer.u32(crc);
  writer.bytes(data);
  return writer.finish();
}

const canonical = (kind: MessageKind, body: Uint8Array) => frame(kind, body.length, crc32(body), body, false);

// ── Encoding ────────────────────────────────────────────────────────────

const compare = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);

function checkClock(value: number, what: string) {
  if (!Number.isInteger(value) || value < 0 || value > MAX_VARINT) fail("model", `${what} must be an integer 0 … 2^53 - 1: ${value}`);
}

function encodeRecordSet(kind: MessageKind, set: RecordSet): Uint8Array {
  const ids = new Set<string>();
  const devices = new Set<string>();
  const note = (id: string) => {
    idBytes(id);
    if (ids.has(id)) fail("model", `id ${id} appears twice`);
    ids.add(id);
  };
  for (const record of set.records) {
    note(record.id);
    checkClock(record.oc, "oc");
    checkClock(record.c, "c");
    if (record.c < record.oc) fail("model", `record ${record.id} was written (c) before it was created (oc)`);
    idBytes(record.op);
    idBytes(record.p);
    devices.add(record.op).add(record.p);
  }
  for (const tombstone of set.tombstones) {
    note(tombstone.id);
    checkClock(tombstone.c, "c");
    idBytes(tombstone.p);
    devices.add(tombstone.p);
  }

  const table = [...devices].sort();
  const index = new Map(table.map((device, i) => [device, i]));
  const records = [...set.records].sort((a, b) => a.oc - b.oc || compare(a.op, b.op) || compare(a.id, b.id));
  const tombstones = [...set.tombstones].sort((a, b) => a.c - b.c || compare(a.p, b.p) || compare(a.id, b.id));

  const writer = new Writer();
  writer.varint(table.length);
  for (const device of table) writer.bytes(idBytes(device));

  writer.varint(records.length);
  let clock = 0;
  for (const record of records) {
    writer.bytes(idBytes(record.id));
    writer.varint(record.oc - clock);
    writer.varint(index.get(record.op)!);
    writer.varint(record.c - record.oc);
    writer.varint(index.get(record.p)!);
    writeItem(writer, record);
    clock = record.oc;
  }

  writer.varint(tombstones.length);
  clock = 0;
  for (const tombstone of tombstones) {
    writer.varint(tombstone.c - clock);
    writer.varint(index.get(tombstone.p)!);
    writer.bytes(idBytes(tombstone.id));
    clock = tombstone.c;
  }
  return canonical(kind, writer.finish());
}

/** The whole board (`boards.snapshot`), canonical form. */
export const encodeSnapshot = (set: RecordSet): Uint8Array => encodeRecordSet("snapshot", set);

/** What one save changed (`board_patches.body`), canonical form. */
export const encodePatch = (set: RecordSet): Uint8Array => encodeRecordSet("patch", set);

/** Items without stamps, in the order given (`stickers.body`), canonical form. */
export function encodeContent(items: CodecItem[]): Uint8Array {
  const ids = new Set<string>();
  const writer = new Writer();
  writer.varint(items.length);
  for (const item of items) {
    if (ids.has(item.id)) fail("model", `id ${item.id} appears twice`);
    if (item.k === "background") fail("model", "content cannot hold a background");
    if (item.k === "comment") fail("model", "content cannot hold a comment");
    ids.add(item.id);
    writer.bytes(idBytes(item.id));
    writeItem(writer, item);
  }
  return canonical("content", writer.finish());
}

// ── Decoding ────────────────────────────────────────────────────────────

const readId = (reader: Reader) => toHex(reader.bytes(8));

function readCount(reader: Reader, minBytes: number): number {
  const count = reader.varint();
  if (count * minBytes > reader.remaining) fail("truncated", "count runs past the body");
  return count;
}

function addClock(base: number, delta: number): number {
  const sum = base + delta;
  if (sum > MAX_VARINT) fail("value", "clock over 2^53 - 1");
  return sum;
}

function decodeRecordSet(reader: Reader): RecordSet {
  const deviceCount = readCount(reader, 8);
  const devices: string[] = [];
  for (let i = 0; i < deviceCount; i += 1) {
    const device = readId(reader);
    if (i > 0 && device <= devices[i - 1]) fail("canonical", "device table is not strictly ascending");
    devices.push(device);
  }
  const used = new Array<boolean>(deviceCount).fill(false);
  const readDevice = (): number => {
    const index = reader.varint();
    if (index >= deviceCount) fail("value", "device index outside the table");
    used[index] = true;
    return index;
  };
  const ids = new Set<string>();
  const note = (id: string) => {
    if (ids.has(id)) fail("value", `id ${id} appears twice`);
    ids.add(id);
  };

  const recordCount = readCount(reader, MIN_RECORD_BYTES);
  const records: LiveRecord[] = [];
  let oc = 0;
  let lastDevice = -1;
  let lastId = "";
  for (let i = 0; i < recordCount; i += 1) {
    const id = readId(reader);
    const step = reader.varint();
    oc = addClock(oc, step);
    const op = readDevice();
    const c = addClock(oc, reader.varint());
    const p = readDevice();
    if (i > 0 && step === 0 && (op < lastDevice || (op === lastDevice && id <= lastId))) {
      fail("canonical", "records are not in (oc, op, id) order");
    }
    const item = readItem(reader, id);
    note(id);
    records.push({ ...item, c, oc, op: devices[op], p: devices[p] });
    lastDevice = op;
    lastId = id;
  }

  const tombstoneCount = readCount(reader, MIN_TOMBSTONE_BYTES);
  const tombstones: Tombstone[] = [];
  let c = 0;
  lastDevice = -1;
  lastId = "";
  for (let i = 0; i < tombstoneCount; i += 1) {
    const step = reader.varint();
    c = addClock(c, step);
    const p = readDevice();
    const id = readId(reader);
    if (i > 0 && step === 0 && (p < lastDevice || (p === lastDevice && id <= lastId))) {
      fail("canonical", "tombstones are not in (c, p, id) order");
    }
    note(id);
    tombstones.push({ c, id, p: devices[p], x: 1 });
    lastDevice = p;
    lastId = id;
  }

  if (reader.remaining > 0) fail("trailing", "bytes after the tombstones");
  if (used.includes(false)) fail("canonical", "device table has an unused entry");
  return { records, tombstones };
}

function decodeContentBody(reader: Reader): CodecItem[] {
  const count = readCount(reader, MIN_CONTENT_ITEM_BYTES);
  const ids = new Set<string>();
  const items: CodecItem[] = [];
  for (let i = 0; i < count; i += 1) {
    const id = readId(reader);
    const item = readItem(reader, id);
    if (item.k === "background") fail("value", "content cannot hold a background");
    if (item.k === "comment") fail("value", "content cannot hold a comment");
    if (ids.has(id)) fail("value", `id ${id} appears twice`);
    ids.add(id);
    items.push(item);
  }
  if (reader.remaining > 0) fail("trailing", "bytes after the items");
  return items;
}

/**
 * Decode a message in canonical (stored) form. A compressed message throws
 * `compressed`: pass it through `inflateMessage` first, or use `unpack`.
 */
export function decodeMessage(message: Uint8Array): DecodedMessage {
  const header = readHeader(message);
  if (header.compressed) fail("compressed", "inflate the message first");
  const stored = message.length - header.bodyOffset;
  if (stored < header.bodyLength) fail("truncated", "body is shorter than its declared length");
  if (stored > header.bodyLength) fail("trailing", "bytes after the body");
  if (crc32(message, header.bodyOffset) !== header.crc) fail("checksum", "body does not match its CRC-32");
  const reader = new Reader(message, header.bodyOffset);
  if (header.kind === "content") return { items: decodeContentBody(reader), kind: "content" };
  return { kind: header.kind, ...decodeRecordSet(reader) };
}

function expectKind<K extends MessageKind>(message: DecodedMessage, kind: K): Extract<DecodedMessage, { kind: K }> {
  if (message.kind !== kind) fail("kind", `expected a ${kind}, got a ${message.kind}`);
  return message as Extract<DecodedMessage, { kind: K }>;
}

const recordSet = ({ records, tombstones }: RecordSet): RecordSet => ({ records, tombstones });

export const decodeSnapshot = (message: Uint8Array): RecordSet => recordSet(expectKind(decodeMessage(message), "snapshot"));
export const decodePatch = (message: Uint8Array): RecordSet => recordSet(expectKind(decodeMessage(message), "patch"));
export const decodeContent = (message: Uint8Array): CodecItem[] => expectKind(decodeMessage(message), "content").items;

/** Use a decoded message as the kind the caller expects. */
export const asKind = expectKind;
