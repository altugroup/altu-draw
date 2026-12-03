// SPDX-License-Identifier: AGPL-3.0-or-later

import { crc32 } from "../codec/crc32";

/**
 * A small zip writer for the account export. Entries are written one at a
 * time to a sink, so only one file is held in memory at once. Text entries
 * are deflated; files that are compressed already (pictures) are stored.
 * Zip64 records are written when the archive needs them (more than 65,535
 * entries or 4 GiB).
 */

export type ZipSink = { write(chunk: Uint8Array): Promise<void> | void };

type Entry = { compressed: number; crc: number; method: number; name: Uint8Array; offset: number; size: number };

const utf8 = new TextEncoder();

async function deflateRaw(bytes: Uint8Array): Promise<Uint8Array> {
  const copy = new Uint8Array(bytes);
  const stream = new Blob([copy.buffer]).stream().pipeThrough(new CompressionStream("deflate-raw"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

/** MS-DOS date and time of `at`, as zip headers carry them. */
function dosTime(at: Date): { date: number; time: number } {
  const year = Math.max(1980, at.getFullYear());
  return {
    date: ((year - 1980) << 9) | ((at.getMonth() + 1) << 5) | at.getDate(),
    time: (at.getHours() << 11) | (at.getMinutes() << 5) | (at.getSeconds() >> 1),
  };
}

class Bytes {
  readonly bytes: Uint8Array;
  private readonly view: DataView;
  private at = 0;

  constructor(length: number) {
    this.bytes = new Uint8Array(length);
    this.view = new DataView(this.bytes.buffer);
  }

  u16(value: number) {
    this.view.setUint16(this.at, value, true);
    this.at += 2;
    return this;
  }

  u32(value: number) {
    this.view.setUint32(this.at, value >>> 0, true);
    this.at += 4;
    return this;
  }

  u64(value: number) {
    this.view.setBigUint64(this.at, BigInt(value), true);
    this.at += 8;
    return this;
  }

  raw(value: Uint8Array) {
    this.bytes.set(value, this.at);
    this.at += value.length;
    return this;
  }
}

const MAX32 = 0xffffffff;

export class ZipWriter {
  private readonly entries: Entry[] = [];
  private offset = 0;
  private readonly stamp: { date: number; time: number };

  constructor(
    private readonly sink: ZipSink,
    at = new Date()
  ) {
    this.stamp = dosTime(at);
  }

  private async put(chunk: Uint8Array) {
    await this.sink.write(chunk);
    this.offset += chunk.length;
  }

  /** Add a file. `compress` deflates it when that makes it smaller. */
  async add(path: string, data: Uint8Array | string, compress = typeof data === "string") {
    const bytes = typeof data === "string" ? utf8.encode(data) : data;
    if (bytes.length >= MAX32) throw new Error(`${path} is too large for the export`);
    const name = utf8.encode(path);
    let body = bytes;
    let method = 0;
    if (compress && bytes.length > 0) {
      const packed = await deflateRaw(bytes);
      if (packed.length < bytes.length) {
        body = packed;
        method = 8;
      }
    }
    const entry: Entry = { compressed: body.length, crc: crc32(bytes), method, name, offset: this.offset, size: bytes.length };
    const header = new Bytes(30 + name.length)
      .u32(0x04034b50)
      .u16(20)
      .u16(0x0800) // names are UTF-8
      .u16(method)
      .u16(this.stamp.time)
      .u16(this.stamp.date)
      .u32(entry.crc)
      .u32(entry.compressed)
      .u32(entry.size)
      .u16(name.length)
      .u16(0)
      .raw(name);
    await this.put(header.bytes);
    await this.put(body);
    this.entries.push(entry);
  }

  /** Write the directory. Nothing can be added afterwards. */
  async finish() {
    const start = this.offset;
    for (const entry of this.entries) {
      const far = entry.offset >= MAX32;
      const extra = far ? new Bytes(12).u16(1).u16(8).u64(entry.offset).bytes : new Uint8Array(0);
      const record = new Bytes(46 + entry.name.length + extra.length)
        .u32(0x02014b50)
        .u16(far ? 45 : 20)
        .u16(far ? 45 : 20)
        .u16(0x0800)
        .u16(entry.method)
        .u16(this.stamp.time)
        .u16(this.stamp.date)
        .u32(entry.crc)
        .u32(entry.compressed)
        .u32(entry.size)
        .u16(entry.name.length)
        .u16(extra.length)
        .u16(0)
        .u16(0)
        .u16(0)
        .u32(0)
        .u32(far ? MAX32 : entry.offset)
        .raw(entry.name)
        .raw(extra);
      await this.put(record.bytes);
    }
    const size = this.offset - start;
    const count = this.entries.length;
    const zip64 = count >= 0xffff || start >= MAX32 || size >= MAX32;
    if (zip64) {
      const end = this.offset;
      await this.put(
        new Bytes(56).u32(0x06064b50).u64(44).u16(45).u16(45).u32(0).u32(0).u64(count).u64(count).u64(size).u64(start).bytes
      );
      await this.put(new Bytes(20).u32(0x07064b50).u32(0).u64(end).u32(1).bytes);
    }
    await this.put(
      new Bytes(22)
        .u32(0x06054b50)
        .u16(0)
        .u16(0)
        .u16(Math.min(count, 0xffff))
        .u16(Math.min(count, 0xffff))
        .u32(Math.min(size, MAX32))
        .u32(Math.min(start, MAX32))
        .u16(0).bytes
    );
  }
}

/** A safe file or folder name from a canvas or folder name. */
export function safeName(name: string, fallback: string): string {
  const cleaned = name
    .normalize("NFC")
    .replace(/[\u0000-\u001f\u007f<>:"/\\|?*]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/^\.+/, "")
    .replace(/[. ]+$/, "")
    .slice(0, 80);
  return cleaned || fallback;
}

/** Hands out paths that are unique in the archive, ignoring case. */
export class PathNames {
  private readonly taken = new Set<string>();

  /** `dir/base` (plus " (2)", " (3)" … when taken); `exts` are reserved together. */
  take(dir: string, base: string, exts: string[] = [""]): string {
    for (let n = 1; ; n += 1) {
      const stem = `${dir}${n === 1 ? base : `${base} (${n})`}`;
      const keys = exts.map((ext) => `${stem}${ext}`.toLowerCase());
      if (keys.some((key) => this.taken.has(key))) continue;
      for (const key of keys) this.taken.add(key);
      return stem;
    }
  }
}
