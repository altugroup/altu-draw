// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** Pan momentum and the soft start of a finger pan (spec §2.2.1). */

const s = (t: number, x: number, y: number) => ({ t, x, y });
const v = (x: number, y: number) => ({ x, y });
/** A finger moving at (vx, vy) px/ms, one sample every `every` ms from t = 0 to `until`. */
const steady = (vx: number, vy: number, until: number, every = 8) => {
  const out = [];
  for (let t = 0; t <= until; t += every) out.push(s(t, 100 + vx * t, 200 + vy * t));
  return out;
};

const track = (t: number, x: number, y: number) => ({ op: "track", position: { x, y }, t });
const at = (op: string, t: number) => ({ op, t });

export const MOMENTUM_GROUPS: Group[] = [
  { fn: "momentum.constants", cases: [{ name: "constants", input: {} }] },
  {
    fn: "momentum.releaseVelocity",
    cases: [
      { name: "no samples", input: { releaseAt: 100, samples: [] } },
      { name: "one sample", input: { releaseAt: 100, samples: [s(96, 10, 10)] } },
      { name: "steady 1 px/ms right, released on the last sample", input: { releaseAt: 200, samples: steady(1, 0, 200) } },
      { name: "steady diagonal, released 8 ms after the last sample", input: { releaseAt: 208, samples: steady(-0.6, 0.8, 200) } },
      { name: "only the last 80 ms count (fast, then slow)", input: { releaseAt: 200, samples: [s(0, 0, 0), s(100, 500, 0), s(120, 510, 0), s(160, 530, 0), s(200, 550, 0)] } },
      { name: "a sample exactly 80 ms before release counts", input: { releaseAt: 180, samples: [s(99, 0, 0), s(100, 40, 0), s(180, 120, 0)] } },
      { name: "held still 40 ms before release still glides", input: { releaseAt: 240, samples: steady(2, 0, 200) } },
      { name: "held still over 40 ms before release: zero", input: { releaseAt: 240.5, samples: steady(2, 0, 200) } },
      { name: "two samples at the same time: zero", input: { releaseAt: 50, samples: [s(50, 0, 0), s(50, 30, 0)] } },
      { name: "only one sample in the window: zero", input: { releaseAt: 200, samples: [s(10, 0, 0), s(190, 50, 50)] } },
      { name: "moved back to the start: zero", input: { releaseAt: 64, samples: [s(0, 0, 0), s(32, 40, 0), s(64, 0, 0)] } },
    ],
  },
  {
    fn: "momentum.glideStart",
    cases: [
      { name: "at rest", input: { velocity: v(0, 0) } },
      { name: "just below the minimum", input: { velocity: v(0.249, 0) } },
      { name: "exactly the minimum", input: { velocity: v(0.15, 0.2) } },
      { name: "ordinary flick", input: { velocity: v(-1.2, 0.5) } },
      { name: "exactly the maximum", input: { velocity: v(0, -8) } },
      { name: "too fast: clamped, direction kept", input: { velocity: v(30, -40) } },
      { name: "not finite", input: { velocity: v(Number.POSITIVE_INFINITY, 0) } },
      { name: "NaN", input: { velocity: v(Number.NaN, 1) } },
    ],
  },
  {
    fn: "momentum.momentumStep",
    cases: [
      { name: "one 120 Hz frame", input: { dtMs: 1000 / 120, velocity: v(2, -1) } },
      { name: "one 60 Hz frame", input: { dtMs: 1000 / 60, velocity: v(2, -1) } },
      { name: "two 60 Hz frames at once", input: { dtMs: 2000 / 60, velocity: v(2, -1) } },
      { name: "a long stall ends the glide", input: { dtMs: 5000, velocity: v(8, 0) } },
      { name: "zero time moves nothing", input: { dtMs: 0, velocity: v(1, 1) } },
      { name: "negative time moves nothing", input: { dtMs: -5, velocity: v(1, 1) } },
      { name: "falls below the stop speed", input: { dtMs: 16, velocity: v(0.02, 0) } },
      { name: "slow but above the stop speed", input: { dtMs: 1, velocity: v(0, 0.03) } },
    ],
  },
  {
    fn: "momentum.glideDistance",
    cases: [
      { name: "1 px/ms", input: { velocity: v(1, 0) } },
      { name: "the minimum release speed", input: { velocity: v(0, 0.25) } },
      { name: "the maximum release speed", input: { velocity: v(4.8, 6.4) } },
    ],
  },
  {
    fn: "momentum.easeInPan",
    cases: [
      { name: "no movement", input: { dx: 0, dy: 0 } },
      { name: "1 px", input: { dx: 1, dy: 0 } },
      { name: "3 px diagonal", input: { dx: -1.8, dy: 2.4 } },
      { name: "most lag (s = R/3)", input: { dx: 0, dy: 10 / 3 } },
      { name: "9.9 px", input: { dx: 9.9, dy: 0 } },
      { name: "exactly R: one-to-one", input: { dx: 6, dy: -8 } },
      { name: "past R: one-to-one", input: { dx: 120, dy: 50 } },
    ],
  },
  {
    fn: "momentum.PanMomentum",
    cases: [
      {
        name: "a flick glides, decays and ends",
        input: {
          ops: [
            track(0, 100, 100),
            track(8, 110, 104),
            track(16, 120, 108),
            track(24, 130, 112),
            at("release", 28),
            at("frame", 36),
            at("frame", 44),
            at("frame", 500),
            at("frame", 3000),
            at("frame", 3016),
          ],
        },
      },
      {
        name: "a slow pan stops where it is",
        input: { ops: [track(0, 100, 100), track(16, 102, 100), track(32, 104, 100), at("release", 33), at("frame", 50)] },
      },
      {
        name: "held still before lifting: no glide",
        input: { ops: [track(0, 0, 0), track(16, 40, 0), track(32, 80, 0), at("release", 100), at("frame", 116)] },
      },
      {
        name: "stop ends a glide at once",
        input: { ops: [track(0, 0, 0), track(10, 0, 20), at("release", 10), at("frame", 18), { op: "stop" }, at("frame", 26)] },
      },
      {
        name: "clear forgets the samples",
        input: { ops: [track(0, 0, 0), track(10, 30, 0), { op: "clear" }, track(20, 31, 0), at("release", 20)] },
      },
      {
        name: "old samples fall out of the window",
        input: { ops: [track(0, 0, 0), track(200, 1000, 0), track(300, 1010, 0), track(310, 1020, 0), at("release", 310), at("frame", 318)] },
      },
      {
        name: "a frame before the release time moves nothing",
        input: { ops: [track(0, 0, 0), track(8, 16, 0), at("release", 10), at("frame", 9), at("frame", 18)] },
      },
    ],
  },
];
