// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * A random v4 UUID. `crypto.randomUUID` only exists in secure contexts, so a
 * tablet opening the canvas over the local network (plain http to a LAN
 * address) has no randomUUID — but it does have getRandomValues.
 */
export function createId(): string {
  if (typeof crypto.randomUUID === "function") {
    return crypto.randomUUID();
  }
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0"));
  return [
    hex.slice(0, 4).join(""),
    hex.slice(4, 6).join(""),
    hex.slice(6, 8).join(""),
    hex.slice(8, 10).join(""),
    hex.slice(10, 16).join(""),
  ].join("-");
}

let itemIdSource: (() => string) | null = null;

/** Tests only: make `createItemId` deterministic (null restores random ids). */
export function setItemIdSource(source: (() => string) | null) {
  itemIdSource = source;
}

/**
 * A new id for a board item (stroke, text box, image): 8 random bytes as 16
 * lower-case hex characters (spec/board-format.md §3).
 */
export function createItemId(): string {
  if (itemIdSource) return itemIdSource();
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  let out = "";
  for (const byte of bytes) out += byte.toString(16).padStart(2, "0");
  return out;
}
