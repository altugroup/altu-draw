// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point } from "../board/types";
import { randomId } from "../codec/ids";
import type { CursorMessage, View } from "../sync/presence";
import type { BoardChannel, Clock, DeviceSends, RealtimeTuning } from "../sync/realtime";
import {
  LaserPress,
  LaserSender,
  LaserTrails,
  followReduce,
  leadingDevice,
  readLaser,
  readPing,
  readReact,
  readSummon,
  type FollowEvent,
  type PressSample,
  type Reaction,
} from "../sync/teaching";
import type { LivePresence } from "./livePresence";

/**
 * The teaching tools on the open board's channel (spec/collaboration.md
 * §7.0–7.5): following someone and being followed, Bring everyone here,
 * the Laser and its pings, and reactions on the audience topic. It lives as
 * long as the channel (`LiveBoard` makes it with the `LivePresence`); the
 * page draws what it holds and tells it when the follower moved the camera
 * or pressed on the board. The pure rules are in `sync/teaching.ts`.
 */

export type TeachingToast =
  | { id: number; kind: "left"; name: string }
  | { id: number; kind: "summoned"; name: string }
  | { id: number; kind: "summoning" };

export type Ping = { at: number; id: number; userId: string; x: number; y: number };
export type Bubble = { at: number; r: Reaction };

const round3 = (value: number) => Math.round(value * 1000) / 1000;

export type LiveTeachingDeps = {
  /** Owner, or editor with access `ok`. */
  canBroadcast: () => boolean;
  clock: Clock;
  joined: () => boolean;
  onChange: () => void;
  room: LivePresence;
  sends: DeviceSends;
  tuning: () => RealtimeTuning;
  visible: () => boolean;
};

export class LiveTeaching {
  /** The presence key this device follows, or null (§7.1). */
  following: string | null = null;
  private leaderUserId: string | null = null;
  /** The newest view of the leader to move to, with a number that grows with each new one. */
  target: { seq: number; view: View } | null = null;
  private targetSeq = 0;
  toast: TeachingToast | null = null;
  private toastSeq = 0;
  /** Trusted entries following this device (§7.1 "{n} following you"). */
  followers = 0;
  readonly trails: LaserTrails;
  pings: Ping[] = [];
  private pingSeq = 0;
  /** userId → the reaction shown on that person's avatar (§7.5). */
  readonly bubbles = new Map<string, Bubble>();
  /** This device's own reaction, shown on the reaction button. */
  ownReaction: Bubble | null = null;
  private lastReactAt = -Infinity;
  /** What screen readers hear for the last reaction (§7.5). */
  announcement: { id: number; name: string; r: Reaction } | null = null;
  private audience: BoardChannel | null = null;
  private readonly press: LaserPress;
  private readonly laser: LaserSender;
  private laserId: string | null = null;
  private timers = new Set<unknown>();
  private readonly listeners = new Set<() => void>();
  private readonly frameListeners = new Set<() => void>();
  private disposed = false;
  /** Bumped on every change the page shows (React reads it). */
  version = 0;

  constructor(private readonly deps: LiveTeachingDeps) {
    const key = deps.room.key;
    this.trails = new LaserTrails(deps.tuning, deps.clock);
    this.laser = new LaserSender(
      key,
      { now: (message) => deps.sends.now("laser", message), queued: (message) => deps.sends.queued("laser", message) },
      deps.tuning,
      deps.clock
    );
    this.press = new LaserPress(
      {
        end: () => this.endTrail(),
        ping: (at) => this.sendPing(at),
        point: (point) => {
          if (this.laserId) this.trails.own(this.laserId, key, point);
          this.laser.add(point);
          this.frame();
        },
        start: (points, t0) => {
          this.laserId = randomId();
          for (const point of points) this.trails.own(this.laserId, key, point);
          this.laser.start(this.laserId, t0, points);
          deps.room.setTeaching({ laser: true });
          this.frame();
        },
      },
      deps.tuning,
      deps.clock
    );
    deps.room.cursorHook = (from, message) => this.cursorArrived(from, message);
    this.gate();
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  /** Laser trails and pings changed (the drawing layer redraws). */
  subscribeFrame = (listener: () => void) => {
    this.frameListeners.add(listener);
    return () => {
      this.frameListeners.delete(listener);
    };
  };

  private bump() {
    if (this.disposed) return;
    this.version += 1;
    this.deps.onChange();
    for (const listener of this.listeners) listener();
  }

  private frame() {
    for (const listener of this.frameListeners) listener();
  }

  private later(run: () => void, ms: number) {
    const timer = this.deps.clock.later(() => {
      this.timers.delete(timer);
      run();
    }, ms);
    this.timers.add(timer);
  }

  get key(): string {
    return this.deps.room.key;
  }

  /** Teaching is on for this channel: the switch, and joined (§7.0). */
  get on(): boolean {
    const tuning = this.deps.tuning();
    return tuning.teaching_enabled && tuning.live_enabled && this.deps.joined();
  }

  /** Others are on the channel. */
  get others(): number {
    return this.deps.room.count;
  }

  /** Whether this device may lead, summon, use the Laser and ping (§7.2, §7.3). */
  get canLead(): boolean {
    return this.on && this.deps.canBroadcast();
  }

  /** How long the follower's camera takes to a new view: `1000 / CURSOR_HZ` (§7.1). */
  get followMs(): number {
    return 1000 / Math.max(0.001, this.deps.tuning().CURSOR_HZ);
  }

  get pingMs(): number {
    return this.deps.tuning().PING_MS;
  }

  /** A person's colour index (§2.1), or null. */
  colourOf(userId: string): number | null {
    return this.deps.room.person(userId)?.colour ?? null;
  }

  private nameOf(userId: string | null): string {
    return (userId && this.deps.room.person(userId)?.name) || "";
  }

  private showToast(toast: Omit<TeachingToast, "id"> & { name?: string }) {
    this.toastSeq += 1;
    this.toast = { ...toast, id: this.toastSeq } as TeachingToast;
  }

  // ── Follow (§7.1, §7.2) ─────────────────────────────────────────────

  private apply(event: FollowEvent) {
    const entries = this.deps.room.followEntries();
    const before = this.following;
    const result = followReduce({ following: this.following }, event, {
      entries,
      joined: this.deps.joined(),
      selfKey: this.key,
      teaching: this.deps.tuning().teaching_enabled && this.deps.tuning().live_enabled,
    });
    const after = result.state.following;
    if (result.toast?.kind === "left") this.showToast({ kind: "left", name: this.nameOf(this.leaderUserId) });
    else if (result.toast?.kind === "summoned") {
      const entry = entries.find((other) => other.key === result.toast!.key);
      this.showToast({ kind: "summoned", name: this.nameOf(entry?.userId ?? null) });
    }
    if (after !== before) {
      this.following = after;
      this.leaderUserId = after ? (entries.find((other) => other.key === after)?.userId ?? null) : null;
      this.target = null;
      this.deps.room.setLocal({ following: after });
      if (after) {
        const view = this.deps.room.viewOfKey(after);
        if (view) this.setTarget(view);
      }
    }
    if (after !== before || result.toast) this.bump();
    return after !== before;
  }

  private setTarget(view: View) {
    this.targetSeq += 1;
    this.target = { seq: this.targetSeq, view };
  }

  /** Follow a person: their leading device (§7.1). */
  follow(userId: string): boolean {
    const entries = this.deps.room.followEntries();
    const key = leadingDevice(entries, userId, this.deps.room.viewTimes());
    if (!key) return false;
    return this.apply({ key, kind: "follow" });
  }

  /** The follower moved the camera, pressed on the board, or chose Stop. */
  stop(kind: "pan" | "zoom" | "press" | "stop") {
    if (this.following !== null) this.apply({ kind });
  }

  /** Presence changed: whether the leader is still there, and who follows this device. */
  presenceChanged() {
    this.apply({ entries: this.deps.room.followEntries(), kind: "presence" });
    this.countFollowers();
  }

  private countFollowers() {
    const on = this.on;
    const n = on ? this.deps.room.followEntries().filter((entry) => entry.following === this.key).length : 0;
    this.deps.room.setTeaching({ leading: n > 0 });
    if (n !== this.followers) {
      this.followers = n;
      this.bump();
    }
  }

  /** The channel's state or the switches changed. */
  gate() {
    const joined = this.deps.joined();
    this.apply({ joined, kind: "channel" });
    this.apply({ kind: "teaching", on: this.deps.tuning().teaching_enabled && this.deps.tuning().live_enabled });
    const open = this.canLead && this.deps.visible() && this.others > 0;
    this.laser.setGate(open);
    if (!joined) {
      this.trails.clear();
      this.pings = [];
      this.frame();
    }
    this.countFollowers();
    this.bump();
  }

  private cursorArrived(from: string, message: CursorMessage) {
    if (from !== this.following || !this.on) return;
    this.setTarget(message.view);
    this.bump();
  }

  /** Bring everyone here (§7.2): the view is this device's visible rectangle. */
  summon(view: View): boolean {
    if (!this.canLead || this.others === 0) return false;
    const rounded = { h: round3(view.h), w: round3(view.w), x: round3(view.x), y: round3(view.y) };
    this.deps.sends.queued("summon", { key: this.key, v: 1, view: rounded });
    this.showToast({ kind: "summoning" });
    this.bump();
    return true;
  }

  // ── Receiving on the main channel ───────────────────────────────────

  /** A `summon`, `laser` or `ping` arrived on the board's channel. */
  receive(event: string, payload: unknown) {
    if (!this.on) return;
    if (event === "summon") {
      const message = readSummon(payload);
      if (!message || message.key === this.key) return;
      const entry = this.deps.room.trustedEntry(message.key);
      if (!entry || entry.role === "viewer") return;
      this.apply({ key: message.key, kind: "summon" });
      if (this.following === message.key) {
        this.setTarget(message.view);
        this.bump();
      }
    } else if (event === "laser") {
      const message = readLaser(payload);
      if (!message || message.key === this.key) return;
      const entry = this.deps.room.trustedEntry(message.key);
      if (!entry) return;
      this.trails.receive(message);
      const last = message.points[message.points.length - 1];
      if (last) this.deps.room.moveArrow(message.key, entry.userId, last[0], last[1]);
      this.frame();
    } else if (event === "ping") {
      const message = readPing(payload);
      if (!message || message.key === this.key) return;
      const entry = this.deps.room.trustedEntry(message.key);
      if (entry) this.addPing(entry.userId, { x: message.x, y: message.y });
    }
  }

  // ── Laser and ping (§7.3, §7.4) ─────────────────────────────────────

  private addPing(userId: string, at: Point) {
    const now = this.deps.clock.now();
    this.pingSeq += 1;
    this.pings = [...this.pings, { at: now, id: this.pingSeq, userId, x: at.x, y: at.y }];
    this.later(() => {
      const cutoff = this.deps.clock.now() - this.deps.tuning().PING_MS;
      this.pings = this.pings.filter((ping) => ping.at > cutoff);
      this.frame();
    }, this.deps.tuning().PING_MS + 1);
    this.frame();
  }

  private sendPing(at: Point) {
    if (!this.canLead) return;
    this.addPing(this.deps.room.userId, at);
    if (this.others > 0 && this.deps.visible()) this.deps.sends.now("ping", { key: this.key, v: 1, x: round3(at.x), y: round3(at.y) });
  }

  private endTrail() {
    this.laser.end();
    this.laserId = null;
    this.deps.room.setTeaching({ laser: false });
  }

  /** The Laser went down on the board (screen px and board units). */
  laserDown(sample: PressSample) {
    if (!this.canLead) return;
    this.press.press(sample);
  }

  laserMove(sample: PressSample) {
    this.press.move(sample);
  }

  /** Released, cancelled, a second finger or Escape: the trail ends with "commit" (§7.3). */
  laserUp() {
    this.press.release();
  }

  get laserActive(): boolean {
    return this.press.active;
  }

  // ── Reactions (§7.5) ────────────────────────────────────────────────

  /** The audience channel joined or left (LiveBoard owns it). */
  setAudience(channel: BoardChannel | null) {
    this.audience = channel;
    this.bump();
  }

  /** The reaction button shows: teaching on and the audience topic joined. */
  get canReact(): boolean {
    return this.on && this.audience?.state === "joined";
  }

  /** Until when the reactions are disabled (REACTION_MIN_MS since the last one). */
  get reactReadyAt(): number {
    return this.lastReactAt + this.deps.tuning().REACTION_MIN_MS;
  }

  react(r: Reaction): boolean {
    if (!this.canReact) return false;
    const now = this.deps.clock.now();
    if (now < this.reactReadyAt) return false;
    if (!this.deps.sends.now("react", { key: this.key, r, v: 1 })) return false;
    this.lastReactAt = now;
    this.ownReaction = { at: now, r };
    const shown = this.ownReaction;
    this.later(() => {
      if (this.ownReaction === shown) this.ownReaction = null;
      this.bump();
    }, this.deps.tuning().REACTION_MS);
    this.later(() => this.bump(), this.deps.tuning().REACTION_MIN_MS);
    this.bump();
    return true;
  }

  /** A broadcast on the audience topic. */
  receiveAudience(event: string, payload: unknown) {
    if (event !== "react" || !this.on) return;
    const message = readReact(payload);
    if (!message || message.key === this.key) return;
    const entry = this.deps.room.trustedEntry(message.key);
    if (!entry) return;
    const bubble = { at: this.deps.clock.now(), r: message.r };
    this.bubbles.set(entry.userId, bubble);
    this.announcement = { id: (this.announcement?.id ?? 0) + 1, name: this.nameOf(entry.userId), r: message.r };
    this.later(() => {
      if (this.bubbles.get(entry.userId) === bubble) this.bubbles.delete(entry.userId);
      this.bump();
    }, this.deps.tuning().REACTION_MS);
    this.bump();
  }

  dispose() {
    this.disposed = true;
    for (const timer of this.timers) this.deps.clock.clear(timer);
    this.timers.clear();
    this.press.dispose();
    this.laser.dispose();
    this.trails.clear();
    this.pings = [];
    this.frame();
    this.frameListeners.clear();
    this.listeners.clear();
    if (this.deps.room.cursorHook) this.deps.room.cursorHook = null;
  }
}
