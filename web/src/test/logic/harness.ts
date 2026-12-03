// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Shared pieces of the logic-vector harness (fixtures/logic/README.md):
 * the JSON encoding of values, the tolerance comparison, a virtual clock and
 * a deterministic id source. Used by the Vitest runner and by the generator
 * in tools/src/fixtures/logic.
 */

import { setItemIdSource } from "../../app/_lib/createId";

export type Tolerance = { abs: number; rel: number };

/** |actual − expected| ≤ abs + rel × |expected|. */
export const DEFAULT_TOLERANCE: Tolerance = { abs: 1e-9, rel: 1e-9 };

// ── JSON form ──────────────────────────────────────────────────────────

/**
 * A value in the vectors' JSON form: non-finite numbers become
 * `{"$num": "Infinity" | "-Infinity" | "NaN"}`, −0 becomes 0, `undefined`
 * properties are left out, a Set becomes a sorted array.
 */
export function toJson(value: unknown): unknown {
  if (typeof value === "number") {
    if (Number.isNaN(value)) return { $num: "NaN" };
    if (value === Infinity) return { $num: "Infinity" };
    if (value === -Infinity) return { $num: "-Infinity" };
    return value === 0 ? 0 : value;
  }
  if (value === null || typeof value === "string" || typeof value === "boolean") return value;
  if (value === undefined) return null;
  if (Array.isArray(value)) return value.map(toJson);
  if (value instanceof Set) return [...value].sort().map(toJson);
  if (typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const key of Object.keys(value as object).sort()) {
      const item = (value as Record<string, unknown>)[key];
      if (item !== undefined && typeof item !== "function") out[key] = toJson(item);
    }
    return out;
  }
  throw new Error(`toJson: unsupported value of type ${typeof value}`);
}

/** The inverse of `toJson` for inputs: `{"$num": …}` becomes the number. */
export function fromJson<T = unknown>(value: unknown): T {
  if (Array.isArray(value)) return value.map((item) => fromJson(item)) as T;
  if (typeof value === "object" && value !== null) {
    const record = value as Record<string, unknown>;
    const keys = Object.keys(record);
    if (keys.length === 1 && keys[0] === "$num") {
      return (record.$num === "NaN" ? NaN : record.$num === "Infinity" ? Infinity : -Infinity) as T;
    }
    const out: Record<string, unknown> = {};
    for (const key of keys) out[key] = fromJson(record[key]);
    return out as T;
  }
  return value as T;
}

/**
 * Compare two values in JSON form. Returns null when they match, or a
 * description of the first difference.
 */
export function mismatch(
  actual: unknown,
  expected: unknown,
  tolerance: Tolerance = DEFAULT_TOLERANCE,
  path = "$"
): string | null {
  if (typeof expected === "number" && typeof actual === "number") {
    const limit = tolerance.abs + tolerance.rel * Math.abs(expected);
    return Math.abs(actual - expected) <= limit ? null : `${path}: ${actual} ≠ ${expected} (± ${limit})`;
  }
  if (expected === null || typeof expected !== "object" || actual === null || typeof actual !== "object") {
    return actual === expected ? null : `${path}: ${JSON.stringify(actual)} ≠ ${JSON.stringify(expected)}`;
  }
  if (Array.isArray(expected) || Array.isArray(actual)) {
    if (!Array.isArray(expected) || !Array.isArray(actual)) return `${path}: array ≠ non-array`;
    if (actual.length !== expected.length) return `${path}: length ${actual.length} ≠ ${expected.length}`;
    for (let index = 0; index < expected.length; index += 1) {
      const diff = mismatch(actual[index], expected[index], tolerance, `${path}[${index}]`);
      if (diff) return diff;
    }
    return null;
  }
  const a = actual as Record<string, unknown>;
  const e = expected as Record<string, unknown>;
  const aKeys = Object.keys(a).sort();
  const eKeys = Object.keys(e).sort();
  if (aKeys.join("\u0000") !== eKeys.join("\u0000")) {
    return `${path}: keys [${aKeys.join(", ")}] ≠ [${eKeys.join(", ")}]`;
  }
  for (const key of eKeys) {
    // "$num" markers are compared exactly, as strings.
    const diff = mismatch(a[key], e[key], tolerance, `${path}.${key}`);
    if (diff) return diff;
  }
  return null;
}

// ── Virtual clock ──────────────────────────────────────────────────────

type Timer = { at: number; id: number; run: () => void };

/**
 * A virtual clock: while installed, `setTimeout`, `clearTimeout`,
 * `performance.now` and `Date.now` are driven by `advance`. Timers fire in
 * time order (ties: the order they were set), at their exact due time.
 */
export class VirtualClock {
  now = 0;
  private timers: Timer[] = [];
  private nextId = 1;
  private saved: (() => void) | null = null;

  set = (run: () => void, ms = 0): number => {
    const id = this.nextId;
    this.nextId += 1;
    this.timers.push({ at: this.now + Math.max(0, ms), id, run });
    return id;
  };

  clear = (id: unknown) => {
    this.timers = this.timers.filter((timer) => timer.id !== id);
  };

  /** Move time forward by `ms`, firing every timer that comes due. */
  advance(ms: number) {
    const end = this.now + ms;
    for (;;) {
      let next: Timer | null = null;
      for (const timer of this.timers) {
        if (timer.at <= end && (!next || timer.at < next.at || (timer.at === next.at && timer.id < next.id))) {
          next = timer;
        }
      }
      if (!next) break;
      this.timers = this.timers.filter((timer) => timer !== next);
      this.now = next.at;
      next.run();
    }
    this.now = end;
  }

  get pending() {
    return this.timers.length;
  }

  install() {
    const g = globalThis as Record<string, unknown>;
    const realSet = g.setTimeout;
    const realClear = g.clearTimeout;
    const realPerfNow = performance.now;
    const realDateNow = Date.now;
    g.setTimeout = this.set;
    g.clearTimeout = this.clear;
    performance.now = () => this.now;
    Date.now = () => this.now;
    this.saved = () => {
      g.setTimeout = realSet;
      g.clearTimeout = realClear;
      performance.now = realPerfNow;
      Date.now = realDateNow;
    };
  }

  uninstall() {
    this.saved?.();
    this.saved = null;
  }
}

// ── Deterministic ids ──────────────────────────────────────────────────

/**
 * While `run` executes, ids made by `createId` and `createItemId` are
 * "new-1", "new-2", … in the order they are made (one counter for both).
 */
export function withIds<T>(run: () => T): T {
  const target = globalThis.crypto as unknown as { randomUUID: () => string };
  const real = target.randomUUID;
  let count = 0;
  const next = () => {
    count += 1;
    return `new-${count}`;
  };
  Object.defineProperty(target, "randomUUID", {
    configurable: true,
    value: next,
    writable: true,
  });
  setItemIdSource(next);
  try {
    return run();
  } finally {
    setItemIdSource(null);
    if (Object.prototype.hasOwnProperty.call(target, "randomUUID")) {
      delete (target as { randomUUID?: unknown }).randomUUID;
    }
    if (target.randomUUID !== real) target.randomUUID = real;
  }
}

/** Run with a virtual clock (starting at `start` ms) and deterministic ids. */
export function withWorld<T>(run: (clock: VirtualClock) => T, start = 0): T {
  const clock = new VirtualClock();
  clock.now = start;
  clock.install();
  try {
    return withIds(() => run(clock));
  } finally {
    clock.uninstall();
  }
}

// ── Function specs ─────────────────────────────────────────────────────

export type FnKind = "function" | "constant" | "sequence";

export type FnSpec = {
  /** The area folder under fixtures/logic. */
  area: string;
  /** The TypeScript file, relative to web/src/app. */
  file: string;
  /** `<module>.<symbol>`: the id used as `fn` in the vector files. */
  id: string;
  /** Each key of `input`, with its type in words. */
  input: Record<string, string>;
  kind: FnKind;
  notes?: string;
  /** The type of `expected`, in words. */
  output: string;
  /** Takes the decoded input, returns the value to encode and compare. */
  run: (input: never) => unknown;
  /**
   * "shared": both apps. "web-sync": part of today's device-to-device sync,
   * which phase 2 replaces; port only what the Supabase store still uses.
   */
  scope: "shared" | "web-sync";
  /** The exported TypeScript symbol the Swift port mirrors. */
  symbol: string;
  /** Overrides the default tolerance for every case of this function. */
  tolerance?: Tolerance;
};

/* eslint-disable @typescript-eslint/no-explicit-any */
export type In = any;

export function area(
  name: string,
  file: string,
  specs: Record<
    string,
    Omit<FnSpec, "area" | "file" | "id" | "kind" | "scope" | "symbol"> &
      Partial<Pick<FnSpec, "file" | "kind" | "scope" | "symbol">>
  >
): FnSpec[] {
  return Object.entries(specs).map(([id, spec]) => ({
    area: name,
    file,
    kind: "function" as FnKind,
    scope: "shared" as const,
    symbol: id.slice(id.indexOf(".") + 1),
    ...spec,
    id,
  }));
}
