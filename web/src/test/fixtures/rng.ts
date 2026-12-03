// SPDX-License-Identifier: AGPL-3.0-or-later

/** A small seeded generator (mulberry32) so fixtures and fuzz runs repeat. */
export type Rng = {
  /** Uniform in [0, 1). */
  next(): number;
  /** Uniform in [min, max). */
  range(min: number, max: number): number;
  /** Integer in [min, max]. */
  int(min: number, max: number): number;
  pick<T>(list: readonly T[]): T;
  /** `bytes` random bytes as lower-case hex. */
  hex(bytes: number): string;
  /** A v4-shaped UUID. */
  uuid(): string;
};

export function createRng(seed: number): Rng {
  let state = seed >>> 0;
  const next = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const int = (min: number, max: number) => min + Math.floor(next() * (max - min + 1));
  const hex = (bytes: number) => {
    let out = "";
    for (let i = 0; i < bytes; i += 1) out += int(0, 255).toString(16).padStart(2, "0");
    return out;
  };
  return {
    hex,
    int,
    next,
    pick: (list) => list[int(0, list.length - 1)],
    range: (min, max) => min + next() * (max - min),
    uuid: () => {
      const h = hex(16).split("");
      h[12] = "4";
      h[16] = "89ab"[int(0, 3)];
      const s = h.join("");
      return `${s.slice(0, 8)}-${s.slice(8, 12)}-${s.slice(12, 16)}-${s.slice(16, 20)}-${s.slice(20)}`;
    },
  };
}
