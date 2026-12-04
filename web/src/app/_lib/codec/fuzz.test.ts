// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { cat } from "../../../test/codec/assemble";
import { randomBoard, RandomDevice, randomItem, toSet } from "../../../test/codec/randomModel";
import { createRng, type Rng } from "../../../test/fixtures/rng";
import { BoardReplica } from "../sync/board-replica";
import { expectQuantized } from "../../../test/codec/expectQuantized";
import {
  bytesEqual,
  canonicalColor,
  CodecError,
  crc32,
  decodeMessage,
  decodePatch,
  decodeSnapshot,
  deflateMessage,
  encodeContent,
  encodePatch,
  encodeSnapshot,
  inflateMessage,
  isTombstone,
  mergeAll,
  mergeRecords,
  readHeader,
  toHex,
  toRecordSet,
  unpack,
  type BoardRecord,
  type CodecErrorCode,
  type CodecItem,
  type DecodedMessage,
  type RecordMap,
  type RecordSet,
} from "./index";
import { frame } from "./message";

/**
 * Seeded property tests. A failure prints the seed and the case number;
 * CODEC_FUZZ_SEED and CODEC_FUZZ_SCALE (a multiplier on the case counts)
 * rerun or widen them.
 */

const SEED = Number(process.env.CODEC_FUZZ_SEED ?? 20261202);
const SCALE = Number(process.env.CODEC_FUZZ_SCALE ?? 1);
const runs = (count: number) => Math.max(1, Math.round(count * SCALE));

/** What a decoder may answer to bytes it is given; nothing else. */
const WIRE_ERRORS: CodecErrorCode[] = ["magic", "version", "kind", "flags", "too-large", "truncated", "trailing", "inflate", "checksum", "utf8", "value", "canonical"];

const encode = (message: DecodedMessage) =>
  message.kind === "content" ? encodeContent(message.items) : message.kind === "patch" ? encodePatch(message) : encodeSnapshot(message);

function expectSameItem(before: CodecItem, after: CodecItem) {
  expect(after.k).toBe(before.k);
  expect(after.id).toBe(before.id);
  if (before.k === "unknown" || after.k === "unknown") {
    expect(after).toMatchObject({ kind: (before as { kind: number }).kind });
    expect(toHex((after as { raw: Uint8Array }).raw)).toBe(toHex((before as { raw: Uint8Array }).raw));
    return;
  }
  expect(toHex(after.extra ?? new Uint8Array(0))).toBe(toHex(before.extra ?? new Uint8Array(0)));
  if (before.k === "stroke" && after.k === "stroke") expectQuantized(before.d, after.d);
  else if (before.k === "text" && after.k === "text") expect(after.d).toEqual({ ...before.d, color: canonicalColor(before.d.color), y: before.d.y === 0 ? 0 : before.d.y });
  else if (before.k === "background" && after.k === "background") expect(after.d).toEqual({ ...before.d, color: canonicalColor(before.d.color) });
  else expect(after.d).toEqual(before.d);
}

function expectSameSet(before: RecordSet, after: RecordSet) {
  const sorted = toRecordSet(new Map<string, BoardRecord>([...before.records, ...before.tombstones].map((record) => [record.id, record])));
  expect(after.records.length).toBe(sorted.records.length);
  sorted.records.forEach((record, i) => {
    const read = after.records[i];
    expect({ c: read.c, oc: read.oc, op: read.op, p: read.p }).toEqual({ c: record.c, oc: record.oc, op: record.op, p: record.p });
    expectSameItem(record, read);
  });
  expect(after.tombstones).toEqual(sorted.tombstones);
}

describe(`property tests (seed ${SEED})`, () => {
  it("random boards: model → bytes → model within one quantization, bytes → model → bytes identical", async () => {
    const rng = createRng(SEED);
    for (let run = 0; run < runs(300); run += 1) {
      const set = toRecordSet(randomBoard(rng));
      const label = `case ${run}`;
      const snapshot = encodeSnapshot(set);
      const read = decodeSnapshot(snapshot);
      expectSameSet(set, read);
      expect(bytesEqual(encodeSnapshot(read), snapshot), label).toBe(true);
      // The same records as a patch differ in one header byte.
      const patch = encodePatch(set);
      expect(bytesEqual(encodePatch(decodePatch(patch)), patch), label).toBe(true);
      // As content (which never holds a background): the order given is kept.
      const items: CodecItem[] = set.records
        .filter((record) => record.k !== "background")
        .map(({ c: _c, oc: _oc, op: _op, p: _p, ...item }) => item as CodecItem)
        .reverse();
      const content = encodeContent(items);
      const readItems = decodeMessage(content);
      if (readItems.kind !== "content") throw new Error("not content");
      readItems.items.forEach((item, i) => expectSameItem(items[i], item));
      expect(bytesEqual(encodeContent(readItems.items), content), label).toBe(true);
      // Through DEFLATE and back.
      if (run % 10 === 0) {
        const packed = await deflateMessage(snapshot);
        expect(bytesEqual(await inflateMessage(packed), snapshot), label).toBe(true);
      }
    }
  });

  it("random patch sequences: merging through the codec equals merging in memory", () => {
    const rng = createRng(SEED + 1);
    for (let run = 0; run < runs(150); run += 1) {
      const label = `case ${run}`;
      const devices = Array.from({ length: rng.int(1, 3) }, () => ({ actor: new RandomDevice(rng), seen: 0, view: new Map() as RecordMap }));
      const truth: RecordMap = new Map();
      const everything: BoardRecord[] = [];
      /** The server: a snapshot and the patches after it, as bytes. */
      let snapshot: Uint8Array | null = null;
      let patches: Uint8Array[] = [];
      const published: BoardRecord[][] = [];

      const saves = rng.int(1, 25);
      for (let save = 0; save < saves; save += 1) {
        const device = rng.pick(devices);
        // Sometimes a device has been offline and sees only its own work.
        if (rng.next() < 0.7) {
          for (; device.seen < published.length; device.seen += 1) mergeRecords(device.view, published[device.seen]);
        }
        const records = device.actor.save(device.view);
        mergeRecords(device.view, records);
        mergeRecords(truth, records);
        everything.push(...records);
        published.push(records);
        patches.push(encodePatch(toSet(records)));
        if (rng.next() < 0.15) {
          // Compaction: fold the patches into a new snapshot.
          snapshot = encodeSnapshot(mergeAll(snapshot ? decodeSnapshot(snapshot) : null, patches.map(decodePatch)));
          patches = [];
        }
      }

      const expected = encodeSnapshot(toRecordSet(truth));
      const open = (order: Uint8Array[]) => encodeSnapshot(mergeAll(snapshot ? decodeSnapshot(snapshot) : null, order.map(decodePatch)));
      expect(bytesEqual(open(patches), expected), label).toBe(true);
      // Any order, and a patch stored twice, give the same board.
      const shuffled = [...patches].sort(() => rng.next() - 0.5);
      expect(bytesEqual(open([...shuffled, ...patches.slice(0, 2)]), expected), label).toBe(true);
      // A snapshot carries everything a later merge needs: old patches
      // applied again on top of it change nothing.
      const compacted = decodeSnapshot(expected);
      const replayed = mergeAll(compacted, published.map((records) => decodePatch(encodePatch(toSet(records)))));
      expect(bytesEqual(encodeSnapshot(replayed), expected), label).toBe(true);

      // The engine's own replica (sync/board-replica.ts) picks the same winners.
      const replica = new BoardReplica("0000000000000000");
      const shuffledRecords = [...everything].sort(() => rng.next() - 0.5);
      replica.merge(shuffledRecords);
      expect(replica.records.size, label).toBe(truth.size);
      for (const [id, record] of truth) {
        const theirs = replica.records.get(id)!;
        expect({ c: theirs.c, p: theirs.p, x: isTombstone(theirs) ? 1 : 0 }, label).toEqual({ c: record.c, p: record.p, x: isTombstone(record) ? 1 : 0 });
      }
    }
  });
});

// ── Corrupt input ───────────────────────────────────────────────────────

function mutate(rng: Rng, input: Uint8Array): Uint8Array {
  const bytes = input.slice();
  const at = () => rng.int(0, Math.max(0, bytes.length - 1));
  const random = (length: number) => Uint8Array.from({ length }, () => rng.int(0, 255));
  switch (rng.int(0, 8)) {
    case 0: {
      if (bytes.length > 0) bytes[at()] ^= 1 << rng.int(0, 7);
      return bytes;
    }
    case 1: {
      if (bytes.length > 0) bytes[at()] = rng.pick([0, 1, 0x7f, 0x80, 0xff, rng.int(0, 255)]);
      return bytes;
    }
    case 2:
      return bytes.subarray(0, at());
    case 3:
      return cat(bytes, random(rng.int(1, 9)));
    case 4: {
      const start = at();
      return cat(bytes.subarray(0, start), bytes.subarray(Math.min(bytes.length, start + rng.int(1, 12))));
    }
    case 5: {
      const start = at();
      return cat(bytes.subarray(0, start), random(rng.int(1, 6)), bytes.subarray(start));
    }
    case 6: {
      const start = at();
      const end = Math.min(bytes.length, start + rng.int(1, 30));
      return cat(bytes.subarray(0, end), bytes.subarray(start, end), bytes.subarray(end));
    }
    case 7: {
      // Several small changes at once.
      for (let i = rng.int(2, 5); i > 0 && bytes.length > 0; i -= 1) bytes[at()] = rng.int(0, 255);
      return bytes;
    }
    default: {
      // A varint-shaped change: stretch a byte into a longer encoding.
      const start = at();
      return cat(bytes.subarray(0, start), [(bytes[start] ?? 0) | 0x80, rng.pick([0, 1, 0x7f])], bytes.subarray(start + 1));
    }
  }
}

/** The body of a canonical message, changed, under a correct header and CRC. */
function mutateBody(rng: Rng, message: Uint8Array): Uint8Array {
  const header = readHeader(message);
  const body = mutate(rng, message.subarray(header.bodyOffset));
  return frame(header.kind, body.length, crc32(body), body, false);
}

function sampleMessages(rng: Rng): Uint8Array[] {
  const out: Uint8Array[] = [];
  for (let i = 0; i < 24; i += 1) {
    const set = toRecordSet(randomBoard(rng, rng.int(1, 6)));
    out.push(i % 3 === 0 ? encodePatch(set) : encodeSnapshot(set));
    if (i % 4 === 0) out.push(encodeContent(Array.from({ length: rng.int(0, 6) }, () => randomItem(rng, rng.hex(8)))));
  }
  return out;
}

describe(`corrupt input (seed ${SEED})`, () => {
  it("a changed body either decodes to a canonical message or fails with a specified error", () => {
    const rng = createRng(SEED + 2);
    const messages = sampleMessages(rng);
    const seen = new Map<string, number>();
    for (let run = 0; run < runs(20000); run += 1) {
      const input = mutateBody(rng, rng.pick(messages));
      let outcome = "ok";
      try {
        const read = decodeMessage(input);
        // Whatever is accepted is canonical: writing it again gives the input.
        if (!bytesEqual(encode(read), input)) outcome = "accepted a non-canonical message";
      } catch (error) {
        outcome = error instanceof CodecError ? error.code : `threw ${error instanceof Error ? error.stack : String(error)}`;
      }
      if (outcome !== "ok" && !WIRE_ERRORS.includes(outcome as CodecErrorCode)) {
        throw new Error(`case ${run}: ${outcome}\ninput: ${toHex(input)}`);
      }
      seen.set(outcome, (seen.get(outcome) ?? 0) + 1);
    }
    if (process.env.CODEC_FUZZ_REPORT) console.log(Object.fromEntries(seen));
    // The fuzzer reaches the parser, not just one early check.
    for (const code of ["ok", "truncated", "trailing", "value", "canonical", "utf8"]) expect(seen.get(code) ?? 0, code).toBeGreaterThan(0);
  });

  it("changed bytes anywhere, stored or compressed, never throw anything else", async () => {
    const rng = createRng(SEED + 3);
    const stored = sampleMessages(rng);
    const messages = [...stored];
    for (const message of stored) messages.push(await deflateMessage(message));
    const seen = new Map<string, number>();
    for (let run = 0; run < runs(6000); run += 1) {
      const input = mutate(rng, rng.pick(messages));
      let outcome = "ok";
      try {
        const read = await unpack(input);
        if (!bytesEqual(encode(read), await inflateMessage(input))) outcome = "accepted a non-canonical message";
      } catch (error) {
        outcome = error instanceof CodecError ? error.code : `threw ${error instanceof Error ? error.stack : String(error)}`;
      }
      if (outcome !== "ok" && !WIRE_ERRORS.includes(outcome as CodecErrorCode)) {
        throw new Error(`case ${run}: ${outcome}\ninput: ${toHex(input)}`);
      }
      seen.set(outcome, (seen.get(outcome) ?? 0) + 1);
    }
    if (process.env.CODEC_FUZZ_REPORT) console.log(Object.fromEntries(seen));
    for (const code of ["magic", "version", "kind", "flags", "checksum", "inflate", "truncated", "trailing"]) expect(seen.get(code) ?? 0, code).toBeGreaterThan(0);
  });

  it("random bytes after a valid header", () => {
    const rng = createRng(SEED + 4);
    for (let run = 0; run < runs(5000); run += 1) {
      const body = Uint8Array.from({ length: rng.int(0, 60) }, () => rng.pick([0, 1, 2, 3, rng.int(0, 255)]));
      const input = frame(rng.pick(["snapshot", "patch", "content"] as const), body.length, crc32(body), body, false);
      try {
        const read = decodeMessage(input);
        expect(bytesEqual(encode(read), input), toHex(input)).toBe(true);
      } catch (error) {
        if (!(error instanceof CodecError) || !WIRE_ERRORS.includes(error.code)) throw new Error(`case ${run}: ${String(error)}\ninput: ${toHex(input)}`);
      }
    }
  });
});
