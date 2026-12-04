// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** `live` strokes, ghosts and the shared token bucket (spec/collaboration.md §4.3, §6.3). */

const ID = "3f9c0a1b2c3d4e5f";
const ID2 = "0a1b2c3d4e5f6a7b";
const PEN = { brush: "pen", color: "#ffffff", fill: null, opacity: 1, width: 2 };
const HIGHLIGHTER = { brush: "highlighter", color: "#ffd400", fill: null, opacity: 0.4, width: 18 };

/** A freehand stroke: one point every `every` ms from `from` to `to` (exclusive), moving 1.5 units right each time. */
const drag = (from: number, to: number, every: number, x0 = 10.5, y = 20.25) => {
  const steps = [];
  for (let at = from, k = 1; at < to; at += every, k += 1) steps.push({ at, kind: "points", points: [{ x: x0 + 1.5 * k, y }] });
  return steps;
};

/** Steps in time order (a stable sort: same-time steps keep their order). */
const byTime = <T extends { at: number }>(steps: T[]) => [...steps].sort((a, b) => a.at - b.at);

const start = (at: number, style = PEN, id = ID) => ({ at, id, kind: "start", point: { x: 10.5, y: 20.25 }, style });

const batch = (n: number, points: number[][], extra: Record<string, unknown> = {}) => ({
  end: false,
  id: ID,
  key: "bob:b1",
  n,
  points,
  shape: null,
  style: PEN,
  tip: points.length ? { hover: false, x: points[points.length - 1][0], y: points[points.length - 1][1] } : null,
  v: 1,
  ...(n === 0 ? { t0: 1_733_312_000_000 } : {}),
  ...extra,
});

const frames = (...ats: number[]) => ats.map((at) => ({ at, kind: "frame" }));

export const LIVE_GROUPS: Group[] = [
  {
    fn: "realtime.liveBatches",
    cases: [
      {
        name: "a stroke shorter than one batch sends nothing (the patch draws it)",
        input: { bucket: null, steps: [start(0), ...drag(16, 200, 16), { at: 200, how: "commit", kind: "end" }], tuning: null, until: 1000 },
      },
      {
        name: "batches every 250 ms with relative times, then the commit marker",
        input: { bucket: null, steps: [start(0), ...drag(16, 700, 16), { at: 700, how: "commit", kind: "end" }], tuning: null, until: 2000 },
      },
      {
        name: "no batch when nothing changed (the pen rests)",
        input: { bucket: null, steps: byTime([start(0), ...drag(16, 300, 50), ...drag(900, 1100, 50, 30), { at: 1200, how: "commit", kind: "end" }]), tuning: null, until: 2000 },
      },
      {
        name: "abandon after batches went: the abandon marker",
        input: { bucket: null, steps: [start(0), ...drag(16, 400, 40), { at: 400, how: "abandon", kind: "end" }], tuning: null, until: 1000 },
      },
      {
        name: "abandon before the first batch: nothing",
        input: { bucket: null, steps: [start(0), ...drag(16, 100, 40), { at: 120, how: "abandon", kind: "end" }], tuning: null, until: 1000 },
      },
      {
        name: "more than LIVE_MAX_POINTS: the rest wait for the next batch",
        input: { bucket: null, steps: [start(0), ...drag(10, 240, 10), { at: 600, how: "commit", kind: "end" }], tuning: { LIVE_MAX_POINTS: 8 }, until: 2000 },
      },
      {
        name: "a shape tool sends its whole geometry, replaced as it grows",
        input: {
          bucket: null,
          steps: [
            { at: 0, id: ID, kind: "start", shape: null, style: PEN },
            { at: 40, kind: "shape", shape: { cx: 100, cy: 100, kind: "circle", r: 5.12345 }, tip: { x: 105.12345, y: 100 } },
            { at: 300, kind: "shape", shape: { cx: 100, cy: 100, kind: "circle", r: 30 }, tip: { x: 130, y: 100 } },
            { at: 520, kind: "shape", shape: { cx: 100, cy: 100, kind: "circle", r: 30 }, tip: { x: 130, y: 100 } },
            { at: 900, how: "commit", kind: "end" },
          ],
          tuning: null,
          until: 2000,
        },
      },
      {
        name: "a snap mid-stroke: the shape replaces the points",
        input: {
          bucket: null,
          steps: [start(0, HIGHLIGHTER), ...drag(20, 300, 20), { at: 800, kind: "shape", shape: { from: { x: 10.5, y: 20.25 }, kind: "line", to: { x: 31.5, y: 20.25 } }, tip: { x: 31.5, y: 20.25 } }, { at: 1000, how: "commit", kind: "end" }],
          tuning: null,
          until: 2000,
        },
      },
      {
        name: "no token at a batch: its points go with the next one",
        input: { bucket: { burst: 1, rate: 1 }, steps: [{ at: 0, count: 1, kind: "spend" }, start(0), ...drag(16, 1600, 50), { at: 1600, how: "commit", kind: "end" }], tuning: null, until: 4000 },
      },
      {
        name: "the gate closes (everyone left) and opens again mid-stroke",
        input: { bucket: null, steps: byTime([start(0), ...drag(16, 1200, 50), { at: 300, kind: "gate", open: false }, { at: 800, kind: "gate", open: true }, { at: 1200, how: "commit", kind: "end" }]), tuning: null, until: 2000 },
      },
      {
        name: "live_strokes false: nothing at all",
        input: { bucket: null, steps: [start(0), ...drag(16, 700, 16), { at: 700, how: "commit", kind: "end" }], tuning: { live_strokes: false }, until: 2000 },
      },
      {
        name: "a longer batch interval from realtime_tuning",
        input: { bucket: null, steps: [start(0), ...drag(25, 1000, 25), { at: 1000, how: "commit", kind: "end" }], tuning: { LIVE_BATCH_MS: 400 }, until: 2000 },
      },
    ],
  },
  {
    fn: "realtime.tokenBucket",
    cases: [
      {
        name: "cursors are dropped and live is kept when the bucket is empty",
        input: { attempts: [0, 0, 0, 0].map((at) => ({ at, event: "live" })).concat([{ at: 10, event: "cursor" }, { at: 10, event: "live" }, { at: 600, event: "live" }]), burst: 4, minMs: 2000, rate: 2, until: 3000 },
      },
      {
        name: "kicks wait for a token, in order",
        input: { attempts: [{ at: 0, event: "live" }, { at: 0, event: "live" }, { at: 0, event: "kick" }, { at: 0, event: "kick" }, { at: 100, event: "cursor" }], burst: 2, minMs: 2000, rate: 4, until: 3000 },
      },
      {
        name: "a patch waits for its 2 s mark and for a token from the same bucket",
        input: {
          attempts: [{ at: 0, event: "patch" }, { at: 500, event: "patch" }, { at: 1990, event: "live" }, { at: 1995, event: "live" }, { at: 1999, event: "cursor" }],
          burst: 3,
          minMs: 2000,
          rate: 1,
          until: 6000,
        },
      },
      {
        name: "drawing while moving: live and patches share 6 a second",
        input: {
          attempts: Array.from({ length: 16 }, (_, k) => ({ at: k * 250, event: "live" })).concat(
            Array.from({ length: 8 }, (_, k) => ({ at: 60 + k * 500, event: "cursor" })),
            [{ at: 1000, event: "patch" }, { at: 2000, event: "patch" }, { at: 2100, event: "kick" }]
          ).sort((a, b) => a.at - b.at),
          burst: 10,
          minMs: 2000,
          rate: 6,
          until: 6000,
        },
      },
    ],
  },
  {
    fn: "presence.ghostSchedule",
    cases: [
      {
        name: "points play back 50 ms after batch 0 arrived, at the speed they were drawn",
        input: {
          events: [{ at: 1000, kind: "live", message: batch(0, [[10, 20, 0], [11, 20, 100], [12, 20, 200]]) }, ...frames(1000, 1049, 1050, 1149, 1150, 1250, 1400)],
          tuning: null,
        },
      },
      {
        name: "later batches append; a late batch is drawn at once up to now",
        input: {
          events: [
            { at: 1000, kind: "live", message: batch(0, [[10, 20, 0], [11, 20, 200]]) },
            { at: 1600, kind: "live", message: batch(1, [[12, 20, 300], [13, 20, 400], [14, 20, 700]]) },
            ...frames(1600, 1700, 1760),
          ],
          tuning: null,
        },
      },
      {
        name: "batch 0 lost: a ghost starts from batch 1, its first point at arrival + the lag",
        input: { events: [{ at: 2000, kind: "live", message: batch(1, [[12, 20, 300], [13, 20, 400]]) }, ...frames(2000, 2050, 2149, 2150)], tuning: null },
      },
      {
        name: "a duplicate or older batch is ignored",
        input: {
          events: [
            { at: 1000, kind: "live", message: batch(0, [[10, 20, 0]]) },
            { at: 1250, kind: "live", message: batch(1, [[11, 20, 250]]) },
            { at: 1260, kind: "live", message: batch(1, [[99, 99, 250]]) },
            { at: 1270, kind: "live", message: batch(0, [[98, 98, 0]]) },
            ...frames(1400),
          ],
          tuning: null,
        },
      },
      {
        name: "the merged record removes the ghost; another id stays",
        input: {
          events: [
            { at: 1000, kind: "live", message: batch(0, [[10, 20, 0]]) },
            { at: 1000, kind: "live", message: batch(0, [[50, 60, 0]], { id: ID2, key: "cid:c1", style: HIGHLIGHTER, tip: null }) },
            ...frames(1100),
            { at: 1500, ids: [ID, "ffffffffffffffff"], kind: "merged" },
            ...frames(1500),
          ],
          tuning: null,
        },
      },
      {
        name: "abandon removes it at once; commit only waits for the merge",
        input: {
          events: [
            { at: 1000, kind: "live", message: batch(0, [[10, 20, 0]]) },
            { at: 1000, kind: "live", message: batch(0, [[50, 60, 0]], { id: ID2 }) },
            ...frames(1100),
            { at: 1300, kind: "live", message: batch(1, [], { end: "abandon", tip: null }) },
            { at: 1300, kind: "live", message: batch(1, [], { end: "commit", id: ID2, tip: null }) },
            ...frames(1300, 6299, 6300),
          ],
          tuning: null,
        },
      },
      {
        name: "no news for GHOST_TIMEOUT_MS: the ghost goes",
        input: { events: [{ at: 1000, kind: "live", message: batch(0, [[10, 20, 0]]) }, ...frames(5999, 6000)], tuning: null },
      },
      {
        name: "another person's batch for the same id is ignored",
        input: {
          events: [{ at: 1000, kind: "live", message: batch(0, [[10, 20, 0]]) }, { at: 1250, kind: "live", message: batch(1, [[90, 90, 250]], { key: "eve:e1" }) }, ...frames(1400)],
          tuning: null,
        },
      },
      {
        name: "a shape replaces the drawing at arrival + the lag",
        input: {
          events: [
            { at: 1000, kind: "live", message: batch(0, [[10, 20, 0], [20, 20, 200]]) },
            { at: 1500, kind: "live", message: batch(1, [], { shape: { from: { x: 10, y: 20 }, kind: "line", to: { x: 40, y: 20 } }, tip: { hover: false, x: 40, y: 20 } }) },
            ...frames(1500, 1550),
          ],
          tuning: null,
        },
      },
      {
        name: "playback delay from realtime_tuning",
        input: { events: [{ at: 1000, kind: "live", message: batch(0, [[10, 20, 0], [11, 20, 100]]) }, ...frames(1099, 1100, 1200)], tuning: { LIVE_BATCH_MS: 100, LIVE_PLAYBACK_DELAY_MS: 200 } },
      },
    ],
  },
];
