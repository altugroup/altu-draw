// SPDX-License-Identifier: AGPL-3.0-or-later

import { fromHex, toHex } from "./bytes";
import { fail } from "./errors";

/**
 * Item and device ids (spec/board-format.md §3): 8 bytes, written in the
 * model as 16 lower-case hex characters. Comparing the strings compares the
 * bytes.
 */

const ID = /^[0-9a-f]{16}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const isId = (value: unknown): value is string => typeof value === "string" && ID.test(value);

export function idBytes(id: string): Uint8Array {
  if (!isId(id)) fail("model", `not an 8-byte hex id: ${String(id)}`);
  return fromHex(id)!;
}

/** 8 random bytes as hex: a new item id or device id. */
export function randomId(): string {
  return toHex(crypto.getRandomValues(new Uint8Array(8)));
}

/**
 * The 8-byte id of an id from before the binary format.
 * - Already 16 lower-case hex characters: unchanged.
 * - A UUID (any version, any case): its 16 bytes folded in half,
 *   out[i] = uuid[i] XOR uuid[i + 8].
 * - Anything else: FNV-1a 64 of its UTF-8 bytes, big-endian.
 * The same old id always gives the same new id, on every device.
 */
export function idFromLegacy(id: string): string {
  if (ID.test(id)) return id;
  if (UUID.test(id)) {
    const bytes = fromHex(id.replace(/-/g, "").toLowerCase())!;
    const out = new Uint8Array(8);
    for (let i = 0; i < 8; i += 1) out[i] = bytes[i] ^ bytes[i + 8];
    return toHex(out);
  }
  let hash = BigInt("0xcbf29ce484222325");
  const prime = BigInt("0x100000001b3");
  const mask = BigInt("0xffffffffffffffff");
  for (const byte of new TextEncoder().encode(id)) {
    hash = ((hash ^ BigInt(byte)) * prime) & mask;
  }
  return hash.toString(16).padStart(16, "0");
}
