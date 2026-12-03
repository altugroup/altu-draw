// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect } from "react";
import {
  bytesEqual,
  decodeSnapshot,
  encodeSnapshot,
  packSnapshot,
  stampContent,
  unpackSnapshot,
  type CodecContent,
} from "../../_lib/codec";

type Timing = {
  canonicalBytes: number;
  decodeMs: number;
  encodeMs: number;
  packMs: number;
  packedBytes: number;
  records: number;
  /** bytes → model → bytes gives the same bytes, also through DEFLATE. */
  roundTrip: boolean;
  unpackMs: number;
};

type CodecApi = { measure(content: CodecContent, rounds?: number): Promise<Timing> };

const median = (values: number[]) => [...values].sort((a, b) => a - b)[Math.floor(values.length / 2)];

async function measure(content: CodecContent, rounds = 15): Promise<Timing> {
  const records = { records: stampContent(content, "00000000000000a1"), tombstones: [] };
  const canonical = encodeSnapshot(records);
  const packed = await packSnapshot(records);
  const times = { decode: [] as number[], encode: [] as number[], pack: [] as number[], unpack: [] as number[] };
  for (let round = 0; round < rounds; round += 1) {
    let start = performance.now();
    encodeSnapshot(records);
    times.encode.push(performance.now() - start);
    start = performance.now();
    decodeSnapshot(canonical);
    times.decode.push(performance.now() - start);
    start = performance.now();
    await packSnapshot(records);
    times.pack.push(performance.now() - start);
    start = performance.now();
    await unpackSnapshot(packed);
    times.unpack.push(performance.now() - start);
  }
  return {
    canonicalBytes: canonical.length,
    decodeMs: median(times.decode),
    encodeMs: median(times.encode),
    packMs: median(times.pack),
    packedBytes: packed.length,
    records: records.records.length,
    roundTrip:
      bytesEqual(encodeSnapshot(decodeSnapshot(canonical)), canonical) &&
      bytesEqual(encodeSnapshot(await unpackSnapshot(packed)), canonical),
    unpackMs: median(times.unpack),
  };
}

export function CodecBench() {
  useEffect(() => {
    (window as unknown as { __codec?: CodecApi }).__codec = { measure };
    return () => {
      delete (window as unknown as { __codec?: CodecApi }).__codec;
    };
  }, []);
  return <p style={{ padding: 16 }}>Codec timing page (development only).</p>;
}
