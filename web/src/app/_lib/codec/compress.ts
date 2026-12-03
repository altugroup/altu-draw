// SPDX-License-Identifier: AGPL-3.0-or-later

import { fail } from "./errors";
import { asKind, decodeMessage, encodeContent, encodePatch, encodeSnapshot, frame, readHeader } from "./message";
import type { CodecItem, DecodedMessage, RecordSet } from "./types";

/**
 * The DEFLATE form of a message (spec/board-format.md §7.2): same header
 * with flag bit 0 set, and the body as a raw DEFLATE stream.
 *
 * This half is asynchronous because the only DEFLATE a browser has built in
 * is `CompressionStream`. Everything else in the codec is synchronous, and a
 * message may always be stored uncompressed (`encode*` alone) when there is
 * no time to wait, e.g. while the page is being closed.
 */

async function pipe(data: Uint8Array, transform: GenericTransformStream, limit: number): Promise<Uint8Array> {
  const writer = transform.writable.getWriter();
  // Errors surface on the reading side; the writes must not go unhandled.
  const written = writer.write(data as Uint8Array<ArrayBuffer>).then(() => writer.close());
  written.catch(() => {});
  const reader = (transform.readable as ReadableStream<Uint8Array>).getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > limit) {
      await reader.cancel().catch(() => {});
      throw new RangeError("output over the limit");
    }
    chunks.push(value);
  }
  await written;
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.length;
  }
  return out;
}

/**
 * The compressed form of a canonical message, or the message itself when
 * DEFLATE would not make it smaller (tiny patches).
 */
export async function deflateMessage(message: Uint8Array): Promise<Uint8Array> {
  const header = readHeader(message);
  if (header.compressed) return message;
  const body = message.subarray(header.bodyOffset);
  const deflated = await pipe(body, new CompressionStream("deflate-raw"), Infinity);
  if (deflated.length >= body.length) return message;
  return frame(header.kind, header.bodyLength, header.crc, deflated, true);
}

/** The canonical form of a message in either form. */
export async function inflateMessage(message: Uint8Array): Promise<Uint8Array> {
  const header = readHeader(message);
  if (!header.compressed) return message;
  let body: Uint8Array;
  try {
    body = await pipe(message.subarray(header.bodyOffset), new DecompressionStream("deflate-raw"), header.bodyLength);
  } catch {
    return fail("inflate", "the DEFLATE stream is damaged or too long");
  }
  if (body.length !== header.bodyLength) fail("inflate", "inflated body is shorter than its declared length");
  return frame(header.kind, header.bodyLength, header.crc, body, false);
}

/** Decode a message in either form. */
export const unpack = async (message: Uint8Array): Promise<DecodedMessage> => decodeMessage(await inflateMessage(message));

const set = ({ records, tombstones }: RecordSet): RecordSet => ({ records, tombstones });

/** `boards.snapshot` bytes → records. */
export const unpackSnapshot = async (message: Uint8Array): Promise<RecordSet> => set(asKind(await unpack(message), "snapshot"));
/** `board_patches.body` bytes → records. */
export const unpackPatch = async (message: Uint8Array): Promise<RecordSet> => set(asKind(await unpack(message), "patch"));
/** `stickers.body` bytes → items. */
export const unpackContent = async (message: Uint8Array): Promise<CodecItem[]> => asKind(await unpack(message), "content").items;

/** Records → `boards.snapshot` bytes (compressed). */
export const packSnapshot = (records: RecordSet): Promise<Uint8Array> => deflateMessage(encodeSnapshot(records));
/** Records → `board_patches.body` bytes (compressed when that is smaller). */
export const packPatch = (records: RecordSet): Promise<Uint8Array> => deflateMessage(encodePatch(records));
/** Items → `stickers.body` bytes. */
export const packContent = (items: CodecItem[]): Promise<Uint8Array> => deflateMessage(encodeContent(items));
