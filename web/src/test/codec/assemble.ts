// SPDX-License-Identifier: AGPL-3.0-or-later

import { fromHex } from "../../app/_lib/codec";
import { Writer } from "../../app/_lib/codec/bytes";
import { crc32 } from "../../app/_lib/codec/crc32";

/**
 * Messages put together byte by byte, following spec/board-format.md and
 * not the encoder: for the hand-checked test and for malformed inputs the
 * encoder would never write.
 */

export type Part = Uint8Array | number[] | string;

/** Concatenate bytes; a string is hex. */
export function cat(...parts: Part[]): Uint8Array {
  const arrays = parts.map((part) => {
    if (typeof part === "string") {
      const bytes = fromHex(part);
      if (!bytes) throw new Error(`not hex: ${part}`);
      return bytes;
    }
    return part instanceof Uint8Array ? part : Uint8Array.from(part);
  });
  const out = new Uint8Array(arrays.reduce((sum, array) => sum + array.length, 0));
  let offset = 0;
  for (const array of arrays) {
    out.set(array, offset);
    offset += array.length;
  }
  return out;
}

export function v(value: number): Uint8Array {
  const writer = new Writer();
  writer.varint(value);
  return writer.finish();
}

export function z(value: number): Uint8Array {
  const writer = new Writer();
  writer.zigzag(value);
  return writer.finish();
}

/** Any double, little-endian (NaN, infinities and −0 included). */
export function f64(value: number): Uint8Array {
  const out = new Uint8Array(8);
  new DataView(out.buffer).setFloat64(0, value, true);
  return out;
}

export function u32(value: number): Uint8Array {
  const out = new Uint8Array(4);
  new DataView(out.buffer).setUint32(0, value >>> 0, true);
  return out;
}

export const SNAPSHOT = 1;
export const PATCH = 2;
export const CONTENT = 3;

type HeaderOverrides = { crc?: number; flags?: number; kind?: number; length?: Part; magic?: Part; version?: number };

/** A message with the body stored as it is; any header field can be forced. */
export function stored(kind: number, body: Uint8Array, o: HeaderOverrides = {}): Uint8Array {
  return cat(o.magic ?? "414342", [o.version ?? 1, o.kind ?? kind, o.flags ?? 0], o.length ?? v(body.length), u32(o.crc ?? crc32(body)), body);
}

/** A raw DEFLATE stream of one stored (uncompressed) block: valid everywhere, and the same bytes everywhere. */
export function deflateStoredBlock(data: Uint8Array): Uint8Array {
  if (data.length > 0xffff) throw new Error("one stored block holds at most 65535 bytes");
  const length = data.length;
  const inverse = ~length & 0xffff;
  return cat([0x01, length & 0xff, length >> 8, inverse & 0xff, inverse >> 8], data);
}

/** A message in DEFLATE form around `stream`, claiming the given body. */
export function deflated(kind: number, body: Uint8Array, stream: Uint8Array, o: HeaderOverrides = {}): Uint8Array {
  return cat("414342", [1, kind, o.flags ?? 1], o.length ?? v(body.length), u32(o.crc ?? crc32(body)), stream);
}

// ── Bodies ──────────────────────────────────────────────────────────────

export const DEVICE_A = "00000000000000a1";
export const DEVICE_B = "00000000000000b2";
export const ID_1 = "1111111111111111";
export const ID_2 = "2222222222222222";
export const ID_3 = "3333333333333333";

export const item = (kind: number, payload: Part): Uint8Array => {
  const bytes = cat(payload);
  return cat(v(kind), v(bytes.length), bytes);
};

type Stamps = { dc?: number; op?: number; p?: number; step?: number };

export const record = (id: string, kindLengthPayload: Uint8Array, s: Stamps = {}): Uint8Array =>
  cat(id, v(s.step ?? 1), v(s.op ?? 0), v(s.dc ?? 0), v(s.p ?? 0), kindLengthPayload);

export const tombstone = (id: string, s: { p?: number; step?: number } = {}): Uint8Array => cat(v(s.step ?? 1), v(s.p ?? 0), id);

export const recordBody = (devices: string[], records: Uint8Array[], tombstones: Uint8Array[] = []): Uint8Array =>
  cat(v(devices.length), ...devices, v(records.length), ...records, v(tombstones.length), ...tombstones);

export const contentBody = (items: [string, Uint8Array][]): Uint8Array =>
  cat(v(items.length), ...items.flatMap(([id, bytes]) => [id, bytes] as Part[]));

type StrokeParts = { color?: Part; fill?: Part; flags?: number; geometry?: Part; opacity?: number; precision?: Part; width?: Part };

/**
 * A stroke payload. Defaults: a white pen dot at the origin, opacity 1,
 * width 1.5, precision 3.
 */
export const strokePayload = (s: StrokeParts = {}): Uint8Array =>
  cat([s.flags ?? 0x00], s.color ?? "00", s.fill ?? "", [s.opacity ?? 200], s.width ?? "60", s.precision ?? z(3), s.geometry ?? cat(v(1), z(0), z(0)));

type TextParts = { color?: Part; numbers?: Part; text?: Part; textLength?: Part };

/** A text payload. Defaults: white, at (0, 0), 260 × 80, font size 18, "hi". */
export function textPayload(t: TextParts = {}): Uint8Array {
  const text = cat(t.text ?? "6869");
  return cat(t.color ?? "00", t.numbers ?? cat(f64(0), f64(0), f64(260), f64(80), f64(18)), t.textLength ?? v(text.length), text);
}

type ImageParts = { format?: number; hash?: Part; layer?: number; numbers?: Part; pixels?: Part };

/** An image payload. Defaults: behind, JPEG, hash ab…ab, 96 × 64 px, at (0, 0), 96 × 64, order 0. */
export const imagePayload = (i: ImageParts = {}): Uint8Array =>
  cat([i.layer ?? 0, i.format ?? 0], i.hash ?? "ab".repeat(32), i.pixels ?? cat(v(96), v(64)), i.numbers ?? cat(f64(0), f64(0), f64(96), f64(64), f64(0)));

/** A snapshot holding one record made of `kindLengthPayload`. */
export const oneRecord = (kindLengthPayload: Uint8Array): Uint8Array =>
  stored(SNAPSHOT, recordBody([DEVICE_A], [record(ID_1, kindLengthPayload)]));
