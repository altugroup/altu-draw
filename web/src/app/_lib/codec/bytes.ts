// SPDX-License-Identifier: AGPL-3.0-or-later

import { fail } from "./errors";

/**
 * The primitives of the binary format (spec/board-format.md §2): bytes,
 * varints, zigzag integers and 64-bit floats. No BigInt and no bit shifts on
 * values over 32 bits: every integer is a double below 2^53.
 */

/** Largest value a varint may hold: 2^53 − 1. */
export const MAX_VARINT = 9007199254740991;
/** Zigzag integers lie in −2^52 … 2^52 − 1. */
export const MIN_ZIGZAG = -4503599627370496;
export const MAX_ZIGZAG = 4503599627370495;

const HEX = Array.from({ length: 256 }, (_, i) => i.toString(16).padStart(2, "0"));

export function toHex(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 1) out += HEX[bytes[i]];
  return out;
}

/** Lower-case hex of even length → bytes; null when it is not that. */
export function fromHex(hex: string): Uint8Array | null {
  if (hex.length % 2 !== 0 || !/^[0-9a-f]*$/.test(hex)) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i += 1) out[i] = parseInt(hex.slice(2 * i, 2 * i + 2), 16);
  return out;
}

export function bytesEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) if (a[i] !== b[i]) return false;
  return true;
}

export class Writer {
  private buffer = new Uint8Array(256);
  private view = new DataView(this.buffer.buffer);
  length = 0;

  private reserve(extra: number) {
    if (this.length + extra <= this.buffer.length) return;
    let size = this.buffer.length * 2;
    while (size < this.length + extra) size *= 2;
    const next = new Uint8Array(size);
    next.set(this.buffer.subarray(0, this.length));
    this.buffer = next;
    this.view = new DataView(next.buffer);
  }

  u8(value: number) {
    this.reserve(1);
    this.buffer[this.length] = value;
    this.length += 1;
  }

  bytes(value: Uint8Array) {
    this.reserve(value.length);
    this.buffer.set(value, this.length);
    this.length += value.length;
  }

  /** Unsigned LEB128, shortest form. `value` is an integer in 0 … 2^53 − 1. */
  varint(value: number) {
    if (!Number.isInteger(value) || value < 0 || value > MAX_VARINT) fail("model", `varint out of range: ${value}`);
    this.reserve(8);
    let rest = value;
    while (rest >= 128) {
      this.buffer[this.length] = (rest % 128) + 128;
      this.length += 1;
      rest = Math.floor(rest / 128);
    }
    this.buffer[this.length] = rest;
    this.length += 1;
  }

  /** A signed integer in −2^52 … 2^52 − 1 as varint(2n) or varint(−2n − 1). */
  zigzag(value: number) {
    if (!Number.isInteger(value) || value < MIN_ZIGZAG || value > MAX_ZIGZAG) fail("model", `zigzag out of range: ${value}`);
    this.varint(value >= 0 ? 2 * value : -2 * value - 1);
  }

  u32(value: number) {
    this.reserve(4);
    this.view.setUint32(this.length, value, true);
    this.length += 4;
  }

  /** IEEE-754 binary64, little-endian. Finite only; −0 is written as +0. */
  f64(value: number) {
    if (!Number.isFinite(value)) fail("model", `not a finite number: ${value}`);
    this.reserve(8);
    this.view.setFloat64(this.length, value === 0 ? 0 : value, true);
    this.length += 8;
  }

  finish(): Uint8Array {
    return this.buffer.slice(0, this.length);
  }
}

export class Reader {
  private readonly data: Uint8Array;
  private readonly view: DataView;
  private readonly end: number;
  pos: number;

  constructor(data: Uint8Array, start = 0, end = data.length) {
    this.data = data;
    this.view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    this.pos = start;
    this.end = end;
  }

  get remaining(): number {
    return this.end - this.pos;
  }

  private need(count: number) {
    if (count > this.end - this.pos) fail("truncated", `need ${count} bytes, ${this.end - this.pos} left`);
  }

  u8(): number {
    this.need(1);
    const value = this.data[this.pos];
    this.pos += 1;
    return value;
  }

  /** A copy of the next `count` bytes. */
  bytes(count: number): Uint8Array {
    this.need(count);
    const value = this.data.slice(this.pos, this.pos + count);
    this.pos += count;
    return value;
  }

  /** A reader over the next `count` bytes; this reader skips past them. */
  sub(count: number): Reader {
    this.need(count);
    const reader = new Reader(this.data, this.pos, this.pos + count);
    this.pos += count;
    return reader;
  }

  varint(): number {
    let value = 0;
    let scale = 1;
    for (let i = 0; i < 8; i += 1) {
      const byte = this.u8();
      value += (byte & 127) * scale;
      if (byte < 128) {
        if (byte === 0 && i > 0) fail("canonical", "varint is not in its shortest form");
        if (value > MAX_VARINT) fail("value", "varint over 2^53 - 1");
        return value;
      }
      scale *= 128;
    }
    return fail("value", "varint longer than 8 bytes");
  }

  zigzag(): number {
    const value = this.varint();
    return value % 2 === 0 ? value / 2 : -(value + 1) / 2;
  }

  u32(): number {
    this.need(4);
    const value = this.view.getUint32(this.pos, true);
    this.pos += 4;
    return value;
  }

  f64(): number {
    this.need(8);
    const value = this.view.getFloat64(this.pos, true);
    this.pos += 8;
    if (!Number.isFinite(value)) fail("value", "float is not finite");
    if (value === 0 && 1 / value < 0) fail("canonical", "float is negative zero");
    return value;
  }
}
