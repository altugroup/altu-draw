// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Camera } from "../../../app/_lib/board/camera";
import { commentAllowed, threadIds, threadsOf, validText, type CommentAction } from "../../../app/_lib/board/comments";
import type { BoardRecord } from "../../../app/_lib/codec/types";
import { audienceTopic, DeviceSends, parseAudienceTopic, tuningFrom } from "../../../app/_lib/sync/realtime";
import { BoardReplica } from "../../../app/_lib/sync/board-replica";
import {
  followEase,
  followReduce,
  LaserPress,
  LaserSender,
  LaserTrails,
  leadingDevice,
  type FollowEntry,
  type FollowEvent,
  type FollowState,
  type LaserMessage,
  type PressSample,
} from "../../../app/_lib/sync/teaching";
import { area, type FnSpec, type In } from "../harness";
import { manualClock } from "./share";

type FollowStep = FollowEvent & { at?: number };

/** Permutations of 0 … n − 1, in lexicographic order. */
function permutations(n: number): number[][] {
  if (n <= 1) return [[...Array(n).keys()]];
  const out: number[][] = [];
  for (const rest of permutations(n - 1)) {
    for (let at = 0; at <= rest.length; at += 1) out.push([...rest.slice(0, at), n - 1, ...rest.slice(at)]);
  }
  return out.sort((a, b) => a.join(",").localeCompare(b.join(",")));
}

/** The threads as plain JSON: ids, texts and flags. */
function threadsJson(records: Iterable<BoardRecord>) {
  return threadsOf(records).map((thread) => ({
    anchor: thread.root.d.anchor,
    author: thread.root.d.author,
    edited: thread.root.d.edited,
    id: thread.root.id,
    replies: thread.replies.map((reply) => ({ author: reply.d.author, edited: reply.d.edited, id: reply.id, text: reply.d.text })),
    resolved: thread.resolved,
    text: thread.root.d.text,
  }));
}

/** The teaching tools and comment pins (spec/collaboration.md §7). */
export const TEACHING_FNS: FnSpec[] = [
  ...area("presence", "_lib/sync/teaching.ts", {
    "presence.followState": {
      input: {
        selfKey: "this device's presence key",
        steps:
          '{ kind: "follow" | "summon", key } | { kind: "pan" | "zoom" | "press" | "stop" } | { kind: "presence", entries: { key, userId, role }[] } (trusted entries, this device left out) | { kind: "channel", joined } | { kind: "teaching", on } (in order; at the start: no entries, joined, teaching on, not following)',
      },
      kind: "sequence",
      notes:
        "§7.1, §7.2: follow and summon set following to a key that is in the last presence entries with role owner or editor (else nothing changes), only while joined and teaching is on; summon toasts summoned. pan, zoom, press and stop end following. A presence change without the leading key ends it with the toast left; with the leader now a viewer it ends silently. Leaving the channel or teaching off ends it silently.",
      output: "{ following, toast: { kind: left | summoned, key } | null }[] (after each step)",
      symbol: "followReduce",
      run: (i: In) => {
        let state: FollowState = { following: null };
        let entries: FollowEntry[] = [];
        let joined = true;
        let teaching = true;
        return (i.steps as FollowStep[]).map((event) => {
          const result = followReduce(state, event, { entries, joined, selfKey: i.selfKey as string, teaching });
          state = result.state;
          if (event.kind === "presence") entries = event.entries;
          if (event.kind === "channel") joined = event.joined;
          if (event.kind === "teaching") teaching = event.on;
          return { following: state.following, toast: result.toast };
        });
      },
    },
    "presence.followEase": {
      input: { duration: "ms (1000 / CURSOR_HZ; 0: reduced motion)", from: "Camera", samples: "ms[]", start: "ms", to: "Camera" },
      notes: "§7.1: x, y and zoom each linear from `from` to `to` over duration from start; `to` from start + duration on (and at once when duration is 0).",
      output: "Camera[] (one per sample)",
      symbol: "followEase",
      run: (i: In) => (i.samples as number[]).map((now) => followEase(i.from as Camera, i.to as Camera, i.start as number, i.duration as number, now)),
    },
    "presence.leadingDevice": {
      input: { entries: "{ key, userId, since }[]", userId: "the person chosen", viewAt: "{ [key]: ms } (when a cursor with a view last arrived)" },
      notes: "§7.1: of the person's entries, the one whose view arrived last (ties: key); else the earliest since (ties: key); null when the person has none.",
      output: "key | null",
      run: (i: In) => leadingDevice(i.entries as { key: string; since: number; userId: string }[], i.userId as string, i.viewAt as Record<string, number>),
    },
    "presence.pingHold": {
      input: {
        steps: '{ at, kind: "down" | "move", screen: { x, y } (px), board: { x, y } } | { at, kind: "up" } (ascending; one press or several)',
        tuning: "object | null (realtime_tuning overrides)",
        until: "ms",
      },
      kind: "sequence",
      notes:
        "§7.3, §7.4: a press does nothing until the pointer moved CURSOR_MIN_MOVE_PX screen px from where it went down; then the trail starts with every sample so far (t = ms since the press). Held still for PING_HOLD_MS: a ping at the press's board point, and the rest of the press does nothing. Released before either: nothing.",
      output: '{ at, kind: "start", t0, points: { x, y, t }[] } | { at, kind: "point", point } | { at, kind: "end" } | { at, kind: "ping", x, y }[]',
      symbol: "LaserPress",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const log: object[] = [];
        const press = new LaserPress(
          {
            end: () => log.push({ at: now(), kind: "end" }),
            ping: (at) => log.push({ at: now(), kind: "ping", x: at.x, y: at.y }),
            point: (point) => log.push({ at: now(), kind: "point", point }),
            start: (points, t0) => log.push({ at: now(), kind: "start", points, t0 }),
          },
          () => tuning,
          clock
        );
        for (const step of i.steps as ({ kind: "down" | "move" } & PressSample | { at: number; kind: "up" })[]) {
          advanceTo(step.at);
          if (step.kind === "down") press.press(step);
          else if (step.kind === "move") press.move(step);
          else press.release();
        }
        advanceTo(i.until as number);
        return log;
      },
    },
    "presence.laserFade": {
      input: {
        events: '{ at, kind: "laser", message } (a laser payload from a trusted key) | { at, kind: "own", id, x, y } (this device\'s own trail) | { at, kind: "frame" } (ascending)',
        tuning: "object | null (realtime_tuning overrides)",
      },
      kind: "sequence",
      notes:
        "§7.3: a received point with time t is drawn from a0 + t + (LIVE_PLAYBACK_DELAY_MS − LIVE_BATCH_MS), a0 = the arrival of batch 0 (a trail first seen at batch n > 0: arrival − its first point's t); an own point at once. Its opacity falls linearly from 1 to 0 over LASER_FADE_MS from then (rounded to 1/1000). Older or duplicate batches and another key's batch for the id are ignored. A trail goes when its last point has faded, or GHOST_TIMEOUT_MS after its last message if nothing of it was ever due.",
      output: "{ at, trails: { id, key, points: { x, y, alpha }[] }[] }[] (one per frame)",
      symbol: "LaserTrails",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const trails = new LaserTrails(() => tuning, clock);
        const frames: object[] = [];
        for (const event of i.events as ({ at: number } & ({ kind: "laser"; message: LaserMessage } | { id: string; kind: "own"; x: number; y: number } | { kind: "frame" }))[]) {
          advanceTo(event.at);
          if (event.kind === "laser") trails.receive(event.message);
          else if (event.kind === "own") trails.own(event.id, "self:d", { x: event.x, y: event.y });
          else frames.push({ at: now(), trails: trails.frame() });
        }
        return frames;
      },
    },
  }),
  ...area("merge", "_lib/sync/teaching.ts", {
    "realtime.laserBatches": {
      input: {
        bucket: "{ rate, burst } | null (default 6 a second, burst 10)",
        steps:
          '{ at, kind: "start", id, t0, points: { x, y, t }[] } | { at, kind: "point", point: { x, y, t } } | { at, kind: "gate", open } | { at, kind: "spend", count } | { at, kind: "end" } (ascending; the gate starts open)',
        tuning: "object | null (realtime_tuning overrides)",
        until: "ms",
      },
      kind: "sequence",
      notes:
        "laser batches (§7.3): the live grid (every LIVE_BATCH_MS from t0, only when points were added, at most LIVE_MAX_POINTS, the rest wait; no token: the points wait). Unlike live, a trail that ends before its first batch went is sent as one batch with end commit; a trail that sent batches ends with its unsent points and end commit (more than LIVE_MAX_POINTS: ordinary batches first). End batches wait for a token. Gate closed: nothing. t0 in batch 0 only; the key is u:d.",
      output: "{ at, message }[]",
      symbol: "LaserSender",
      run: (i: In) => {
        const { advanceTo, clock, now } = manualClock();
        const tuning = tuningFrom(i.tuning ?? null);
        const rate = (i.bucket as { burst: number; rate: number } | null)?.rate ?? 6;
        const burst = (i.bucket as { burst: number; rate: number } | null)?.burst ?? 10;
        const sent: { at: number; message: LaserMessage }[] = [];
        const device = new DeviceSends((_event, payload) => sent.push({ at: now(), message: payload as LaserMessage }), { ...tuning, CLIENT_MSG_BURST: burst, CLIENT_MSG_PER_S: rate }, clock);
        const sender = new LaserSender("u:d", { now: (m) => device.now("laser", m), queued: (m) => device.queued("laser", m) }, () => tuning, clock);
        sender.setGate(true);
        type Step =
          | { at: number; id: string; kind: "start"; points: { t: number; x: number; y: number }[]; t0: number }
          | { at: number; kind: "point"; point: { t: number; x: number; y: number } }
          | { at: number; kind: "gate"; open: boolean }
          | { at: number; count: number; kind: "spend" }
          | { at: number; kind: "end" };
        for (const step of i.steps as Step[]) {
          advanceTo(step.at);
          if (step.kind === "start") sender.start(step.id, step.t0, step.points);
          else if (step.kind === "point") sender.add(step.point);
          else if (step.kind === "gate") sender.setGate(step.open);
          else if (step.kind === "spend") for (let k = 0; k < step.count; k += 1) device.bucket.take(now());
          else sender.end();
        }
        advanceTo(i.until as number);
        return sent;
      },
    },
  }),
  ...area("share", "_lib/sync/realtime.ts", {
    "share.audienceTopic": {
      input: { boardId: "uuid (any case)", epoch: "number" },
      notes: "§7.5: board:<lower-case uuid>:<decimal epoch>:audience.",
      output: "string",
      run: (i: In) => audienceTopic(i.boardId as string, i.epoch as number),
    },
    "share.parseAudienceTopic": {
      input: { topic: "string" },
      notes: "The SQL board_audience_topic: a main topic (share.parseBoardTopic) followed by :audience; null otherwise (a main topic too).",
      output: "{ boardId, epoch } | null",
      run: (i: In) => parseAudienceTopic(i.topic as string),
    },
  }),
  ...area("comments", "_lib/board/comments.ts", {
    "comments.threads": {
      input: {
        device: "this replica's device id",
        patches: "{ records: comment records (codec JSON model with stamps), tombstones: { id, c, p }[] }[]",
        snapshot: "same | null",
      },
      notes:
        "§7.6.1, §7.6.3: the snapshot and every patch merged per item (last writer wins) in every order of the patches; the threads are the same for every order. A thread per live root (anchor set); its replies the live comments naming it; threads by the root's (at, oc, op, id), replies by (at, oc, op, id); orphans left out; resolved threads kept.",
      output: "{ orders: number (orders tried), threads: { id, anchor, author, text, edited, resolved, replies: { id, author, text, edited }[] }[] }",
      symbol: "threadsOf",
      run: (i: In) => {
        type Set = { records: BoardRecord[]; tombstones: { c: number; id: string; p: string }[] };
        const all = (set: Set): BoardRecord[] => [...set.records, ...set.tombstones.map((t) => ({ ...t, x: 1 as const }))];
        const patches = i.patches as Set[];
        const orders = permutations(patches.length);
        let first: string | null = null;
        let threads: unknown = null;
        for (const order of orders) {
          const replica = new BoardReplica(i.device as string);
          if (i.snapshot) replica.merge(all(i.snapshot as Set));
          for (const index of order) replica.merge(all(patches[index]));
          const out = threadsJson(replica.records.values());
          const json = JSON.stringify(out);
          if (first === null) {
            first = json;
            threads = out;
          } else if (json !== first) {
            throw new Error(`threads differ for order ${order.join(",")}`);
          }
        }
        return { orders: orders.length, threads };
      },
    },
    "comments.canAct": {
      input: {
        action: "add | reply | resolve | edit | delete (delete of a root is Delete thread)",
        author: "the comment's author token, or \"\" (none); absent for add",
        owner: "boolean (this account owns the board)",
        self: "this device's own author token on the board | null (none yet, or signed out)",
        shared: "boolean (anyone else on the board)",
        writable: "boolean (this device may change the board now)",
      },
      notes: "§7.6.4: nothing unless writable; add, reply and resolve when writable; edit only one's own comment (\"\" counts as one's own on an unshared board); delete one's own, or anything as the owner.",
      output: "boolean",
      symbol: "commentAllowed",
      run: (i: In) =>
        commentAllowed({
          action: i.action as CommentAction,
          ...(i.author !== undefined ? { author: i.author as string } : {}),
          owner: i.owner as boolean,
          self: i.self as string | null,
          shared: i.shared as boolean,
          writable: i.writable as boolean,
        }),
    },
    "comments.validText": {
      input: { text: "string" },
      notes: "§7.6.4: trimmed of white space at both ends; 1 … 2000 Unicode scalar values after trimming, else null.",
      output: "string | null",
      run: (i: In) => validText(i.text as string),
    },
    "comments.deleteThread": {
      input: { records: "comment records and tombstones (codec JSON model)", root: "the root's id" },
      notes: "§7.6.1: the ids to delete for Delete thread: the root, then every live reply naming it, by id.",
      output: "id[]",
      symbol: "threadIds",
      run: (i: In) => threadIds(i.root as string, i.records as BoardRecord[]),
    },
  }),
];
