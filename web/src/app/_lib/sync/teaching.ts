// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Camera } from "../board/camera";
import type { Point } from "../board/types";
import type { View } from "./presence";
import { realClock, type Clock, type RealtimeTuning } from "./realtime";

/**
 * The teaching tools (spec/collaboration.md §7.0–7.5), the pure part:
 * follow state and easing, the Laser press (trail or ping), the `laser`
 * batches a device sends, the trails it plays back, and the readers of
 * `summon`, `laser`, `ping` and `react`. No I/O; `store/liveTeaching.ts`
 * drives them. Vectors: `presence.followState`, `presence.followEase`,
 * `presence.leadingDevice`, `presence.pingHold`, `presence.laserFade`
 * (fixtures/logic/presence/), `realtime.laserBatches` (fixtures/logic/merge/).
 */

const round3 = (value: number) => Math.round(value * 1000) / 1000;
const finite = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);
const ID = /^[0-9a-f]{16}$/;
const MAX_READ_POINTS = 4096;

// ── Follow (§7.1, §7.2) ─────────────────────────────────────────────────

export type FollowEntry = { key: string; role: "owner" | "editor" | "viewer"; userId: string };

export type FollowEvent =
  /** Follow this presence key (the avatar menu). */
  | { kind: "follow"; key: string }
  /** A summon from this key arrived (§7.2). */
  | { kind: "summon"; key: string }
  /** The follower panned, zoomed, pressed on the board or chose Stop. */
  | { kind: "pan" | "zoom" | "press" | "stop" }
  /** The trusted presence entries now (this device's own left out). */
  | { kind: "presence"; entries: FollowEntry[] }
  | { kind: "channel"; joined: boolean }
  | { kind: "teaching"; on: boolean };

export type FollowState = { following: string | null };
export type FollowToast = null | { kind: "left" | "summoned"; key: string };

/**
 * What one event does to following (§7.1 "Stopping", §7.2). `entries` is
 * the trusted presence seen last (the reducer keeps none): a leader that is
 * not among them, or is a viewer there, cannot be followed.
 */
export function followReduce(
  state: FollowState,
  event: FollowEvent,
  context: { entries: readonly FollowEntry[]; joined: boolean; selfKey: string; teaching: boolean }
): { state: FollowState; toast: FollowToast } {
  const none = { state: { following: null }, toast: null };
  const same = { state, toast: null };
  const leader = (key: string) => context.entries.find((entry) => entry.key === key) ?? null;
  const canLead = (key: string) => {
    const entry = leader(key);
    return entry !== null && entry.role !== "viewer" && key !== context.selfKey;
  };
  switch (event.kind) {
    case "follow":
      if (!context.teaching || !context.joined || !canLead(event.key)) return same;
      return { state: { following: event.key }, toast: null };
    case "summon":
      if (!context.teaching || !context.joined || !canLead(event.key)) return same;
      return { state: { following: event.key }, toast: { key: event.key, kind: "summoned" } };
    case "pan":
    case "zoom":
    case "press":
    case "stop":
      return state.following === null ? same : none;
    case "presence": {
      if (state.following === null) return same;
      const entry = event.entries.find((other) => other.key === state.following);
      if (!entry) return { state: { following: null }, toast: { key: state.following, kind: "left" } };
      return entry.role === "viewer" ? none : same;
    }
    case "channel":
      return event.joined || state.following === null ? same : none;
    case "teaching":
      return event.on || state.following === null ? same : none;
  }
}

/**
 * The device to follow when someone chooses Follow on a person (§7.1): of
 * that person's entries, the one whose `cursor` with a view arrived last
 * (`viewAt`: key → local time); failing that, the earliest `since`, ties
 * by key.
 */
export function leadingDevice(
  entries: readonly { key: string; since: number; userId: string }[],
  userId: string,
  viewAt: Readonly<Record<string, number>>
): string | null {
  const mine = entries.filter((entry) => entry.userId === userId);
  if (mine.length === 0) return null;
  let best: string | null = null;
  for (const entry of mine) {
    const at = viewAt[entry.key];
    if (at === undefined) continue;
    if (best === null || at > viewAt[best] || (at === viewAt[best] && entry.key < best)) best = entry.key;
  }
  if (best !== null) return best;
  return [...mine].sort((a, b) => a.since - b.since || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))[0].key;
}

/** The camera `now` while moving from `from` to `to` over `duration` ms from `start`: every field linear. */
export function followEase(from: Camera, to: Camera, start: number, duration: number, now: number): Camera {
  if (duration <= 0 || now >= start + duration) return { ...to };
  const f = Math.max(0, (now - start) / duration);
  return { x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f, zoom: from.zoom + (to.zoom - from.zoom) * f };
}

// ── Messages (§7.2–7.5) ─────────────────────────────────────────────────

export type SummonMessage = { key: string; v: 1; view: View };
/** `[x, y, t]`: board units (1/1000), ms since the trail's `t0`. */
export type LaserPoint = [number, number, number];
export type LaserMessage = { end: false | "commit"; id: string; key: string; n: number; points: LaserPoint[]; t0?: number; v: 1 };
export type PingMessage = { key: string; v: 1; x: number; y: number };
export const REACTIONS = ["thumbs", "question", "party", "hand"] as const;
export type Reaction = (typeof REACTIONS)[number];
export type ReactMessage = { key: string; r: Reaction; v: 1 };

const record = (payload: unknown): Record<string, unknown> | null =>
  payload && typeof payload === "object" && !Array.isArray(payload) ? (payload as Record<string, unknown>) : null;

export function readSummon(payload: unknown): SummonMessage | null {
  const m = record(payload);
  if (!m || m.v !== 1 || typeof m.key !== "string") return null;
  const view = record(m.view);
  if (!view || !finite(view.x) || !finite(view.y) || !finite(view.w) || !finite(view.h) || view.w < 0 || view.h < 0) return null;
  return { key: m.key, v: 1, view: { h: view.h, w: view.w, x: view.x, y: view.y } };
}

export function readLaser(payload: unknown): LaserMessage | null {
  const m = record(payload);
  if (!m || m.v !== 1 || typeof m.key !== "string" || typeof m.id !== "string" || !ID.test(m.id)) return null;
  if (!Number.isSafeInteger(m.n) || (m.n as number) < 0) return null;
  if (m.t0 !== undefined && !finite(m.t0)) return null;
  if (m.end !== false && m.end !== "commit") return null;
  if (!Array.isArray(m.points) || m.points.length > MAX_READ_POINTS) return null;
  const points: LaserPoint[] = [];
  for (const point of m.points) {
    if (!Array.isArray(point) || point.length !== 3 || !point.every(finite)) return null;
    points.push([point[0], point[1], point[2]]);
  }
  return { end: m.end, id: m.id, key: m.key, n: m.n as number, points, ...(m.t0 !== undefined ? { t0: m.t0 as number } : {}), v: 1 };
}

export function readPing(payload: unknown): PingMessage | null {
  const m = record(payload);
  if (!m || m.v !== 1 || typeof m.key !== "string" || !finite(m.x) || !finite(m.y)) return null;
  return { key: m.key, v: 1, x: m.x, y: m.y };
}

export function readReact(payload: unknown): ReactMessage | null {
  const m = record(payload);
  if (!m || m.v !== 1 || typeof m.key !== "string" || !REACTIONS.includes(m.r as Reaction)) return null;
  return { key: m.key, r: m.r as Reaction, v: 1 };
}

// ── The Laser press (§7.3, §7.4) ────────────────────────────────────────

export type PressSample = { at: number; board: Point; screen: Point };

export type PressHandlers = {
  /** The trail starts: every sample since the press, `t` = ms since the press. */
  start(points: { t: number; x: number; y: number }[], t0: number): void;
  /** A later sample of a started trail. */
  point(point: { t: number; x: number; y: number }): void;
  /** The press ended with a started trail. */
  end(): void;
  /** Held still for `PING_HOLD_MS`: a ping at the press point. */
  ping(at: Point): void;
};

/**
 * One press with the Laser tool: nothing until the pointer moved
 * `CURSOR_MIN_MOVE_PX` screen px from where it went down (then the trail
 * starts with every sample so far), or a ping when it was held still for
 * `PING_HOLD_MS` (then the rest of the press does nothing). Released
 * before either: nothing.
 */
export class LaserPress {
  private down: PressSample | null = null;
  private samples: PressSample[] = [];
  private state: "idle" | "pending" | "trail" | "pinged" = "idle";
  private timer: unknown = null;

  constructor(
    private readonly handlers: PressHandlers,
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  get active(): boolean {
    return this.state !== "idle";
  }

  press(sample: PressSample) {
    this.cancel();
    this.down = sample;
    this.samples = [sample];
    this.state = "pending";
    this.timer = this.clock.later(() => {
      this.timer = null;
      if (this.state !== "pending" || !this.down) return;
      this.state = "pinged";
      this.handlers.ping({ x: this.down.board.x, y: this.down.board.y });
    }, Math.max(0, this.tuning().PING_HOLD_MS));
  }

  move(sample: PressSample) {
    const down = this.down;
    if (!down) return;
    const t = (s: PressSample) => ({ t: Math.max(0, Math.round(s.at - down.at)), x: s.board.x, y: s.board.y });
    if (this.state === "pending") {
      this.samples.push(sample);
      if (Math.hypot(sample.screen.x - down.screen.x, sample.screen.y - down.screen.y) < this.tuning().CURSOR_MIN_MOVE_PX) return;
      this.clearTimer();
      this.state = "trail";
      this.handlers.start(this.samples.map(t), down.at);
      this.samples = [];
    } else if (this.state === "trail") {
      this.handlers.point(t(sample));
    }
  }

  release() {
    const was = this.state;
    this.cancel();
    if (was === "trail") this.handlers.end();
  }

  private clearTimer() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }

  private cancel() {
    this.clearTimer();
    this.down = null;
    this.samples = [];
    this.state = "idle";
  }

  dispose() {
    this.cancel();
  }
}

// ── Sending a trail (§7.3) ──────────────────────────────────────────────

export type LaserSends = { now(message: LaserMessage): boolean; queued(message: LaserMessage): void };

type Trail = { id: string; n: number; points: LaserPoint[]; sent: number; t0: number; tickAt: number };

/**
 * The `laser` batches of this device's trail: the `live` grid (every
 * `LIVE_BATCH_MS` from `t0`, only when points were added, at most
 * `LIVE_MAX_POINTS`), only while the gate is open. Unlike `live`, a short
 * trail is sent: one ending before its first batch goes as one batch with
 * `end: "commit"`; a trail that sent batches ends with the points not yet
 * sent and `end: "commit"`. End batches wait for a token.
 */
export class LaserSender {
  private trail: Trail | null = null;
  private timer: unknown = null;
  private open = false;

  constructor(
    private readonly key: string,
    private readonly sends: LaserSends,
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  /** Others present, visible, may broadcast, joined, teaching on. */
  setGate(open: boolean) {
    this.open = open;
    if (!open) this.cancelTimer();
    else this.schedule();
  }

  get streaming(): boolean {
    return this.trail !== null && this.open;
  }

  start(id: string, t0: number, points: { t: number; x: number; y: number }[]) {
    this.cancelTimer();
    this.trail = { id, n: 0, points: [], sent: 0, t0, tickAt: t0 };
    for (const point of points) this.trail.points.push([round3(point.x), round3(point.y), Math.round(point.t)]);
    this.schedule();
  }

  add(point: { t: number; x: number; y: number }) {
    if (!this.trail) return;
    this.trail.points.push([round3(point.x), round3(point.y), Math.round(point.t)]);
    this.schedule();
  }

  end() {
    const trail = this.trail;
    this.cancelTimer();
    this.trail = null;
    if (!trail || !this.open) return;
    const max = Math.max(1, Math.floor(this.tuning().LIVE_MAX_POINTS));
    let rest = trail.points.slice(trail.sent);
    if (trail.n === 0 && rest.length === 0) return;
    // More than one batch's worth left: all but the last go as ordinary batches, waiting their turn.
    while (rest.length > max) {
      this.sends.queued(this.message(trail, false, rest.slice(0, max)));
      trail.n += 1;
      rest = rest.slice(max);
    }
    this.sends.queued(this.message(trail, "commit", rest));
  }

  private schedule() {
    const trail = this.trail;
    if (!trail || this.timer !== null || !this.open || trail.points.length <= trail.sent) return;
    const batch = Math.max(1, this.tuning().LIVE_BATCH_MS);
    const now = this.clock.now();
    let due = Math.max(trail.t0 + batch, trail.tickAt + batch);
    if (due < now) due = trail.t0 + Math.ceil((now - trail.t0) / batch) * batch;
    this.timer = this.clock.later(() => {
      this.timer = null;
      this.tick(due);
    }, due - now);
  }

  private tick(due: number) {
    const trail = this.trail;
    if (!trail || !this.open) return;
    trail.tickAt = due;
    if (trail.points.length <= trail.sent) return;
    const next = Math.min(trail.points.length, trail.sent + Math.max(1, Math.floor(this.tuning().LIVE_MAX_POINTS)));
    if (this.sends.now(this.message(trail, false, trail.points.slice(trail.sent, next)))) {
      trail.n += 1;
      trail.sent = next;
    }
    this.schedule();
  }

  private message(trail: Trail, end: false | "commit", points: LaserPoint[]): LaserMessage {
    return { end, id: trail.id, key: this.key, n: trail.n, points, ...(trail.n === 0 ? { t0: trail.t0 } : {}), v: 1 };
  }

  private cancelTimer() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }

  dispose() {
    this.cancelTimer();
    this.trail = null;
  }
}

// ── Playing trails back (§7.3) ──────────────────────────────────────────

type Playing = { a0: number; dues: number[]; id: string; key: string; lastAt: number; lastN: number; points: Point[] };

export type DrawnTrail = { id: string; key: string; points: { alpha: number; x: number; y: number }[] };

/**
 * Laser trails: other people's played back like ghosts (`a0 + t + lag`),
 * this device's own drawn as its points come (no lag). Each point fades from
 * 1 to 0 over `LASER_FADE_MS` from when it is drawn; a trail goes when its
 * last point has faded, or `GHOST_TIMEOUT_MS` after its last message when
 * nothing of it was ever due.
 */
export class LaserTrails {
  private readonly trails = new Map<string, Playing>();

  constructor(
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  /** A `laser` message from a trusted key. */
  receive(message: LaserMessage) {
    const now = this.clock.now();
    const tuning = this.tuning();
    const lag = Math.max(0, tuning.LIVE_PLAYBACK_DELAY_MS - tuning.LIVE_BATCH_MS);
    let trail = this.trails.get(message.id);
    if (trail && trail.key !== message.key) return;
    if (!trail) {
      const first = message.n === 0 ? 0 : (message.points[0]?.[2] ?? 0);
      trail = { a0: now - first, dues: [], id: message.id, key: message.key, lastAt: now, lastN: -1, points: [] };
      this.trails.set(message.id, trail);
    } else if (message.n <= trail.lastN) {
      return;
    }
    trail.lastAt = now;
    trail.lastN = message.n;
    for (const [x, y, t] of message.points) {
      trail.points.push({ x, y });
      trail.dues.push(trail.a0 + t + lag);
    }
  }

  /** A point of this device's own trail, drawn at once. */
  own(id: string, key: string, point: Point) {
    const now = this.clock.now();
    let trail = this.trails.get(id);
    if (!trail) {
      trail = { a0: now, dues: [], id, key, lastAt: now, lastN: 0, points: [] };
      this.trails.set(id, trail);
    }
    trail.lastAt = now;
    trail.points.push({ x: point.x, y: point.y });
    trail.dues.push(now);
  }

  clear() {
    this.trails.clear();
  }

  get size(): number {
    return this.trails.size;
  }

  /** The trails at `now` (points due, with their opacity); faded and timed-out trails are dropped. */
  frame(now = this.clock.now()): DrawnTrail[] {
    const { GHOST_TIMEOUT_MS, LASER_FADE_MS } = this.tuning();
    const fade = Math.max(1, LASER_FADE_MS);
    const out: DrawnTrail[] = [];
    for (const trail of [...this.trails.values()]) {
      const last = trail.dues.length > 0 ? trail.dues[trail.dues.length - 1] : null;
      if (last === null ? now - trail.lastAt >= GHOST_TIMEOUT_MS : now - last >= fade && now - trail.lastAt >= fade) {
        this.trails.delete(trail.id);
        continue;
      }
      const points: DrawnTrail["points"] = [];
      for (let i = 0; i < trail.points.length; i += 1) {
        const due = trail.dues[i];
        if (due > now) break;
        const alpha = Math.max(0, 1 - (now - due) / fade);
        points.push({ alpha: Math.round(alpha * 1000) / 1000, x: trail.points[i].x, y: trail.points[i].y });
      }
      if (points.length > 0) out.push({ id: trail.id, key: trail.key, points });
    }
    return out;
  }

  /** Whether anything is (still) to be drawn after `now`. */
  busy(): boolean {
    return this.trails.size > 0;
  }
}

/** Ping ring (§7.4) at `elapsed` ms of `PING_MS`: radius (screen px) and opacity, ease-out; null when over. */
export function pingRing(elapsed: number, duration: number, reducedMotion: boolean): { alpha: number; radius: number } | null {
  if (elapsed < 0 || elapsed >= duration || duration <= 0) return null;
  const f = elapsed / duration;
  const ease = 1 - (1 - f) * (1 - f);
  return reducedMotion ? { alpha: 1 - ease, radius: 24 } : { alpha: 1 - ease, radius: 40 * ease };
}
