// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The live channel of an open board (spec/collaboration.md §4): the
 * `RealtimeTransport` interface the store talks to, its tunable constants,
 * the topic, the client's token bucket, the throttle of `patch` broadcasts
 * and the decision a receiver makes for a `patch` message. The supabase-js
 * implementation is in `realtimeSupabase.ts`; tests use a fake.
 *
 * Phase 1 sends and acts on `patch`, `kick` and `rotate`; phase 2 adds
 * `cursor` and presence (`presence.ts`); phase 3 adds `live` (`live.ts`)
 * and the one token bucket every broadcast of a device shares
 * (`DeviceSends`).
 */

// ── Tunable constants (§4.8) ────────────────────────────────────────────

export type RealtimeTuning = {
  CLIENT_MSG_BURST: number;
  CLIENT_MSG_PER_S: number;
  CURSOR_HZ: number;
  CURSOR_IDLE_MS: number;
  CURSOR_MIN_MOVE_PX: number;
  CURSOR_ROOM_MAX: number;
  GAP_WAIT_MS: number;
  GHOST_TIMEOUT_MS: number;
  HIDDEN_LEAVE_MS: number;
  LIVE_BATCH_MS: number;
  LIVE_MAX_POINTS: number;
  LIVE_PLAYBACK_DELAY_MS: number;
  LIVE_RESYNC_MS: number;
  LIVE_UPLOAD_MS: number;
  LASER_FADE_MS: number;
  PING_HOLD_MS: number;
  PING_MS: number;
  REACTION_MIN_MS: number;
  REACTION_MS: number;
  PATCH_BROADCAST_MAX: number;
  PATCH_BROADCAST_MIN_MS: number;
  PRESENCE_MIN_MS: number;
  /** The channel at all: false keeps every client on polling (§4.8). */
  live_enabled: boolean;
  /** `live` stroke streaming: false sends and draws no `live` (strokes appear on the patch, profile P3). */
  live_strokes: boolean;
  /** Follow, Bring everyone here, laser, ping, reactions and the audience topic (§7.0); comment pins are not affected. */
  teaching_enabled: boolean;
};

export const DEFAULT_TUNING: RealtimeTuning = {
  CLIENT_MSG_BURST: 10,
  CLIENT_MSG_PER_S: 6,
  CURSOR_HZ: 2,
  CURSOR_IDLE_MS: 1000,
  CURSOR_MIN_MOVE_PX: 4,
  CURSOR_ROOM_MAX: 8,
  GAP_WAIT_MS: 250,
  GHOST_TIMEOUT_MS: 5000,
  HIDDEN_LEAVE_MS: 60_000,
  LIVE_BATCH_MS: 250,
  LIVE_MAX_POINTS: 512,
  LIVE_PLAYBACK_DELAY_MS: 300,
  LIVE_RESYNC_MS: 120_000,
  LIVE_UPLOAD_MS: 500,
  LASER_FADE_MS: 1500,
  PING_HOLD_MS: 500,
  PING_MS: 1000,
  REACTION_MIN_MS: 1000,
  REACTION_MS: 3000,
  PATCH_BROADCAST_MAX: 262_144,
  PATCH_BROADCAST_MIN_MS: 2000,
  PRESENCE_MIN_MS: 2000,
  live_enabled: true,
  live_strokes: true,
  teaching_enabled: true,
};

const FLAGS = new Set(["live_enabled", "live_strokes", "teaching_enabled"]);

/**
 * `app_config.realtime_tuning` over the defaults: keys as named, numbers
 * (`live_enabled` and `live_strokes` booleans); unknown keys, wrong types
 * and negative or non-finite numbers are ignored.
 */
export function tuningFrom(overrides: unknown): RealtimeTuning {
  const out: RealtimeTuning = { ...DEFAULT_TUNING };
  if (!overrides || typeof overrides !== "object" || Array.isArray(overrides)) return out;
  for (const [key, value] of Object.entries(overrides as Record<string, unknown>)) {
    if (!(key in DEFAULT_TUNING)) continue;
    if (FLAGS.has(key)) {
      if (typeof value === "boolean") (out as Record<string, number | boolean>)[key] = value;
    } else if (typeof value === "number" && Number.isFinite(value) && value >= 0) {
      (out as Record<string, number | boolean>)[key] = value;
    }
  }
  return out;
}

// ── Topic (§4.1) ────────────────────────────────────────────────────────

const TOPIC = /^board:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):(0|[1-9][0-9]{0,17})$/;

/** `board:<lower-case uuid>:<decimal epoch>`. */
export function boardTopic(boardId: string, epoch: number): string {
  return `board:${boardId.toLowerCase()}:${Math.max(0, Math.trunc(epoch))}`;
}

/** The board's audience topic (§7.5): `board:<lower-case uuid>:<decimal epoch>:audience`. */
export function audienceTopic(boardId: string, epoch: number): string {
  return `${boardTopic(boardId, epoch)}:audience`;
}

/** The SQL `board_audience_topic`: the board and epoch of a well-formed audience topic, else null. */
export function parseAudienceTopic(topic: string): { boardId: string; epoch: number } | null {
  return topic.endsWith(":audience") ? parseBoardTopic(topic.slice(0, -":audience".length)) : null;
}

/** The SQL `board_topic`: the board and epoch of a well-formed topic, else null. */
export function parseBoardTopic(topic: string): { boardId: string; epoch: number } | null {
  const match = TOPIC.exec(topic);
  return match ? { boardId: match[1], epoch: Number(match[2]) } : null;
}

// ── The transport (§4.7) ────────────────────────────────────────────────

/** This device's presence entry (§4.6). */
export type PresenceState = {
  colourIndex: number;
  device: "web" | "ipad";
  deviceId: string;
  displayName: string;
  editingTextId: string | null;
  following: string | null;
  role: "owner" | "editor" | "viewer";
  since: number;
  tool: string;
  userId: string;
  v: 1;
};

export type ChannelState = "joining" | "joined" | "closed" | "denied";
export type ChannelEvent = "patch" | "live" | "cursor" | "kick" | "summon" | "laser" | "ping" | "react";

export interface BoardChannel {
  readonly state: ChannelState;
  /**
   * Put one broadcast on the wire; dropped unless joined. The token comes
   * first from the device's one bucket (`DeviceSends`, §4.3), which every
   * sender of the board shares.
   */
  send(event: ChannelEvent, payload: object): void;
  /** Replace this device's presence. */
  track(presence: PresenceState): void;
  /** Everyone else's presence entries. */
  peers(): PresenceState[];
  refreshToken(accessToken: string): void;
  leave(): void;
}

export type ChannelHandlers = {
  onMessage(event: string, payload: unknown): void;
  onPresence(peers: PresenceState[]): void;
  /** "denied": the join was refused by RLS (not retried). */
  onState(state: ChannelState): void;
};

export interface RealtimeTransport {
  join(topic: string, presence: PresenceState, handlers: ChannelHandlers): BoardChannel;
  /**
   * Join a board's audience topic (§7.5): broadcast only, no presence
   * (`track` does nothing, `peers` is empty). A transport without it has no
   * reactions.
   */
  joinAudience?(topic: string, handlers: ChannelHandlers): BoardChannel;
  /** The app came to the front or went online: channels waiting to rejoin try at once (§4.7). */
  wake?(): void;
}

/** Rejoin after a drop: 1, 2, 5, 10 s, then every 30 s (§4.7). */
export const RECONNECT_MS = [1000, 2000, 5000, 10_000, 30_000];

// ── Token bucket (§4.3) ─────────────────────────────────────────────────

/** `CLIENT_MSG_PER_S` tokens a second, at most `CLIENT_MSG_BURST` saved up. */
export class TokenBucket {
  private tokens: number;
  private at: number;

  constructor(
    private readonly rate: number,
    private readonly burst: number,
    now: number
  ) {
    this.tokens = burst;
    this.at = now;
  }

  private fill(now: number) {
    if (now > this.at) {
      this.tokens = Math.min(this.burst, this.tokens + ((now - this.at) / 1000) * this.rate);
      this.at = now;
    }
  }

  /** Take a token if there is one. */
  take(now: number): boolean {
    this.fill(now);
    if (this.tokens < 1) return false;
    this.tokens -= 1;
    return true;
  }

  /** Milliseconds until a token is there (0 when one is). */
  waitMs(now: number): number {
    this.fill(now);
    return this.tokens >= 1 ? 0 : Math.ceil(((1 - this.tokens) / this.rate) * 1000);
  }
}

// ── Receiving a patch (§4.4) ────────────────────────────────────────────

export type PatchMessage = { patch_b64?: string; seq: number; v: 1 };

/** Read a `patch` payload; null for one this version does not know. */
export function readPatchMessage(payload: unknown): PatchMessage | null {
  if (!payload || typeof payload !== "object") return null;
  const { patch_b64, seq, v } = payload as Record<string, unknown>;
  if (v !== 1 || typeof seq !== "number" || !Number.isSafeInteger(seq) || seq < 1) return null;
  if (patch_b64 !== undefined && typeof patch_b64 !== "string") return null;
  return patch_b64 === undefined ? { seq, v } : { patch_b64, seq, v };
}

/**
 * What a receiver does with a `patch` message of seq `seq` when the board's
 * copy holds everything up to `rowSeq`: ignore it (already merged), merge
 * its body (the very next seq, with a body that decodes), or catch up with
 * `board_changes` (a gap, no body, or a body that fails to decode).
 */
export function patchDecision(rowSeq: number, seq: number, hasBody: boolean, decodes: boolean): "ignore" | "merge" | "catch-up" {
  if (seq <= rowSeq) return "ignore";
  if (seq === rowSeq + 1 && hasBody && decodes) return "merge";
  return "catch-up";
}

// ── Sending patches (§4.3) ──────────────────────────────────────────────

export type Clock = {
  clear(timer: unknown): void;
  later(run: () => void, ms: number): unknown;
  now(): number;
};

export const realClock: Clock = {
  clear: (timer) => clearTimeout(timer as ReturnType<typeof setTimeout>),
  later: (run, ms) => setTimeout(run, ms),
  now: () => Date.now(),
};

/**
 * The `patch` broadcasts of one device for one board: at most one per
 * `PATCH_BROADCAST_MIN_MS`. A patch stored sooner after the previous
 * broadcast waits for the mark; if more than one waited, one message goes
 * with the highest seq and no body. A body longer than `PATCH_BROADCAST_MAX`
 * characters is left out. Each message also needs a token from the bucket
 * (it waits for one).
 */
export class PatchBroadcaster {
  private lastSent = -Infinity;
  private waiting: { body: string | null; seq: number }[] = [];
  private timer: unknown = null;

  constructor(
    private readonly send: (payload: PatchMessage) => void,
    private readonly tuning: () => RealtimeTuning,
    private readonly bucket: TokenBucket,
    private readonly clock: Clock = realClock
  ) {}

  /** The outbox stored a patch with seq `seq`; `body` is its base64 as stored. */
  stored(seq: number, body: string | null) {
    this.waiting.push({ body, seq });
    this.schedule();
  }

  private schedule() {
    if (this.timer !== null || this.waiting.length === 0) return;
    const now = this.clock.now();
    const wait = Math.max(this.lastSent + this.tuning().PATCH_BROADCAST_MIN_MS - now, this.bucket.waitMs(now), 0);
    if (wait === 0) this.flush();
    else this.timer = this.clock.later(() => {
      this.timer = null;
      this.flush();
    }, wait);
  }

  private flush() {
    const now = this.clock.now();
    if (this.waiting.length === 0) return;
    if (now < this.lastSent + this.tuning().PATCH_BROADCAST_MIN_MS || !this.bucket.take(now)) {
      this.schedule();
      return;
    }
    const waiting = this.waiting;
    this.waiting = [];
    const seq = Math.max(...waiting.map((entry) => entry.seq));
    const body = waiting.length === 1 ? waiting[0].body : null;
    this.lastSent = now;
    this.send(body !== null && body.length <= this.tuning().PATCH_BROADCAST_MAX ? { patch_b64: body, seq, v: 1 } : { seq, v: 1 });
  }

  dispose() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
    this.waiting = [];
  }
}

/**
 * Every broadcast of one device on one board goes through one token bucket
 * (§4.3: `CLIENT_MSG_PER_S`, bursts of `CLIENT_MSG_BURST`): `cursor` is
 * dropped when it is empty, `live` is refused (the caller keeps its points
 * for the next batch), `kick` waits for a token, in order. `patch` waits
 * too, in `PatchBroadcaster`, which is handed the same `bucket`.
 */
export class DeviceSends {
  readonly bucket: TokenBucket;
  private queue: { event: ChannelEvent; payload: object }[] = [];
  private timer: unknown = null;

  constructor(
    private readonly raw: (event: ChannelEvent, payload: object) => void,
    tuning: RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {
    this.bucket = new TokenBucket(tuning.CLIENT_MSG_PER_S, tuning.CLIENT_MSG_BURST, clock.now());
  }

  /** Send now if a token is there; false when it was not (nothing sent). */
  now(event: ChannelEvent, payload: object): boolean {
    if (!this.bucket.take(this.clock.now())) return false;
    this.raw(event, payload);
    return true;
  }

  /** Send when a token is there, after whatever already waits. */
  queued(event: ChannelEvent, payload: object) {
    this.queue.push({ event, payload });
    this.drain();
  }

  private drain() {
    if (this.timer !== null) return;
    while (this.queue.length > 0) {
      const now = this.clock.now();
      if (!this.bucket.take(now)) {
        this.timer = this.clock.later(() => {
          this.timer = null;
          this.drain();
        }, Math.max(1, this.bucket.waitMs(now)));
        return;
      }
      const next = this.queue.shift()!;
      this.raw(next.event, next.payload);
    }
  }

  dispose() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
    this.queue = [];
  }
}

/** A `kick` payload this version understands, or null. */
export function readKick(payload: unknown): { reason: string; userId: string } | null {
  if (!payload || typeof payload !== "object") return null;
  const { reason, userId, v } = payload as Record<string, unknown>;
  if (v !== 1 || typeof userId !== "string" || typeof reason !== "string") return null;
  return { reason, userId };
}

/** A `rotate` payload this version understands, or null. */
export function readRotate(payload: unknown): { epoch: number } | null {
  if (!payload || typeof payload !== "object") return null;
  const { epoch, v } = payload as Record<string, unknown>;
  if (v !== 1 || typeof epoch !== "number" || !Number.isSafeInteger(epoch) || epoch < 0) return null;
  return { epoch };
}
