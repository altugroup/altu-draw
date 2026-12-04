// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point, StrokeGeometry } from "../../../app/_lib/board/types";
import { GhostStrokes, LiveSender, type LiveMessage, type LiveStyle } from "../../../app/_lib/sync/live";
import { DeviceSends, PatchBroadcaster, tuningFrom, type ChannelEvent } from "../../../app/_lib/sync/realtime";
import { area, type FnSpec, type In } from "../harness";
import { manualClock } from "./share";

type LiveStep =
  | { at: number; id: string; kind: "start"; point?: Point | null; shape?: StrokeGeometry | null; style: LiveStyle }
  | { at: number; kind: "points"; points: Point[] }
  | { at: number; kind: "shape"; shape: StrokeGeometry; tip?: Point | null }
  | { at: number; kind: "gate"; open: boolean }
  | { at: number; kind: "spend"; count: number }
  | { at: number; how: "commit" | "abandon"; kind: "end" };

type GhostEvent =
  | { at: number; kind: "live"; message: LiveMessage }
  | { at: number; ids: string[]; kind: "merged" }
  | { at: number; kind: "frame" };

/** `live` strokes and the shared token bucket (spec/collaboration.md §4.3, §6.3). */
export const LIVE_FNS: FnSpec[] = [
  ...area("merge", "_lib/sync/live.ts", {
    "realtime.liveBatches": {
      input: {
        bucket: "{ rate, burst } | null (default 6 a second, burst 10)",
        steps:
          '{ at, kind: "start", id, style, point?: { x, y } (freehand), shape?: geometry (a shape tool) } | { at, kind: "points", points: { x, y }[] (appended) } | { at, kind: "shape", shape, tip? } (a snap or a shape drag) | { at, kind: "gate", open } | { at, kind: "spend", count } (other traffic takes tokens) | { at, kind: "end", how: commit | abandon } (ascending; the gate starts open)',
        tuning: "object | null (realtime_tuning overrides)",
        until: "ms",
      },
      kind: "sequence",
      notes:
        "live batches (§4.3): on a grid every LIVE_BATCH_MS from the stroke's start (the first LIVE_BATCH_MS after it), only when something changed; points [x, y, t] with t = ms since t0 when the point was first seen, at most LIVE_MAX_POINTS (the rest wait); a shape sends its whole rounded geometry and no points; t0 in batch 0 only; tip = the last point (hover false) or the shape step's tip. No live at all for a stroke that ends before its first batch went; otherwise an end batch (commit or abandon, points empty, shape null), which waits for a token. No token at a batch: its points wait for the next. Gate closed or live_strokes false: nothing. The key is u:d.",
      output: "{ at, message }[]",
      symbol: "LiveSender",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const rate = (i.bucket as { burst: number; rate: number } | null)?.rate ?? 6;
        const burst = (i.bucket as { burst: number; rate: number } | null)?.burst ?? 10;
        const sent: { at: number; message: LiveMessage }[] = [];
        const device = new DeviceSends((_event, payload) => sent.push({ at: now(), message: payload as LiveMessage }), { ...tuning, CLIENT_MSG_BURST: burst, CLIENT_MSG_PER_S: rate }, clock);
        const sender = new LiveSender("u:d", { now: (m) => device.now("live", m), queued: (m) => device.queued("live", m) }, () => tuning, clock);
        sender.setGate(true);
        let points: Point[] = [];
        for (const step of i.steps as LiveStep[]) {
          advanceTo(step.at);
          if (step.kind === "start") {
            points = step.point ? [step.point] : [];
            const geometry: StrokeGeometry | null = step.point ? { kind: "freehand", points } : (step.shape ?? null);
            sender.start(step.id, step.style, geometry, step.point ? { hover: false, ...step.point } : null);
          } else if (step.kind === "points") {
            points.push(...step.points);
            const last = points[points.length - 1];
            sender.update({ kind: "freehand", points }, last ? { hover: false, ...last } : null);
          } else if (step.kind === "shape") {
            sender.update(step.shape, step.tip ? { hover: false, ...step.tip } : null);
          } else if (step.kind === "gate") {
            sender.setGate(step.open);
          } else if (step.kind === "spend") {
            for (let k = 0; k < step.count; k += 1) device.bucket.take(now());
          } else {
            sender.end(step.how);
          }
        }
        advanceTo(i.until as number);
        return sent;
      },
    },
    "realtime.tokenBucket": {
      input: {
        attempts: '{ at, event: "cursor" | "live" | "kick" | "patch" }[] (ascending)',
        burst: "number (CLIENT_MSG_BURST)",
        minMs: "number (PATCH_BROADCAST_MIN_MS)",
        rate: "number (CLIENT_MSG_PER_S)",
        until: "ms",
      },
      kind: "sequence",
      notes:
        "One bucket for every broadcast of the device (§4.3), full at t = 0: a cursor without a token is dropped; a live batch without one is kept (its points go with the next batch); a kick waits for a token, in order; a patch waits in the patch throttle (minMs, then a token). Logged: cursor and live at the attempt (sent | dropped | kept), kick and patch when they go (sent).",
      output: "{ at, event, result }[]",
      symbol: "DeviceSends",
      file: "_lib/sync/realtime.ts",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = { ...tuningFrom(null), CLIENT_MSG_BURST: i.burst as number, CLIENT_MSG_PER_S: i.rate as number, PATCH_BROADCAST_MIN_MS: i.minMs as number };
        const log: { at: number; event: string; result: string }[] = [];
        const raw = (event: ChannelEvent) => {
          if (event === "kick" || event === "patch") log.push({ at: now(), event, result: "sent" });
        };
        const device = new DeviceSends(raw, tuning, clock);
        const patches = new PatchBroadcaster(() => raw("patch"), () => tuning, device.bucket, clock);
        let seq = 0;
        for (const attempt of i.attempts as { at: number; event: ChannelEvent }[]) {
          advanceTo(attempt.at);
          if (attempt.event === "cursor") log.push({ at: now(), event: "cursor", result: device.now("cursor", {}) ? "sent" : "dropped" });
          else if (attempt.event === "live") log.push({ at: now(), event: "live", result: device.now("live", {}) ? "sent" : "kept" });
          else if (attempt.event === "kick") device.queued("kick", {});
          else patches.stored((seq += 1), null);
        }
        advanceTo(i.until as number);
        return log;
      },
    },
  }),
  ...area("presence", "_lib/sync/live.ts", {
    "presence.ghostSchedule": {
      input: {
        events:
          '{ at, kind: "live", message } (a live payload from someone in presence) | { at, kind: "merged", ids } (records merged) | { at, kind: "frame" } (ascending)',
        tuning: "object | null (realtime_tuning overrides)",
      },
      kind: "sequence",
      notes:
        "Ghost strokes (§6.3): a point with time t shows from a0 + t + (LIVE_PLAYBACK_DELAY_MS − LIVE_BATCH_MS), a0 = the local time batch 0 arrived (a ghost started from a later batch: its arrival − its first point's t); a shape from its batch's arrival + the same lag; duplicate or older batches ignored; another key's batch for the id ignored. Gone on a merged record with its id, at once on end abandon, and GHOST_TIMEOUT_MS after its last message. end commit only refreshes the timeout. Each frame lists the strokes drawn, oldest first (nothing before its first point is due).",
      output: "{ at, strokes: Stroke[] }[] (one per frame)",
      symbol: "GhostStrokes",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const ghosts = new GhostStrokes(() => tuning, clock);
        const frames: { at: number; strokes: unknown[] }[] = [];
        for (const event of i.events as GhostEvent[]) {
          advanceTo(event.at);
          if (event.kind === "live") ghosts.receive(event.message);
          else if (event.kind === "merged") ghosts.merged(event.ids);
          else {
            ghosts.tick(now());
            frames.push({ at: now(), strokes: [...ghosts.strokes()] });
          }
        }
        return frames;
      },
    },
  }),
];
