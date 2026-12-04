// SPDX-License-Identifier: AGPL-3.0-or-later

// One load-test participant (docs/COLLAB-REALTIME-SPIKE.md §7): a headless
// supabase-js client on a real private board channel, driven by the app's
// own sending logic (LiveSender, CursorSender, PatchBroadcaster and the one
// token bucket, DeviceSends), so the counts measure the real P2 rules.
// Run through run.mjs (it loads the web's TypeScript).
import { createClient } from "../../node_modules/@supabase/supabase-js/dist/index.mjs";
import { LiveSender } from "../../src/app/_lib/sync/live.ts";
import { CursorSender } from "../../src/app/_lib/sync/presence.ts";
import { DeviceSends, PatchBroadcaster, tuningFrom } from "../../src/app/_lib/sync/realtime.ts";

export const TUNING = tuningFrom({});
/** One global tick drives every bot: a Pencil sample every 8 ms is two points a tick. */
export const TICK_MS = 16;

const hex16 = () => [...crypto.getRandomValues(new Uint8Array(8))].map((b) => b.toString(16).padStart(2, "0")).join("");

/**
 * A synthetic Pencil trace: handwriting-like loops at about 125 samples a
 * second, the speed of a pen writing (≈ 150 board units a second).
 */
export function trace(seed, ms) {
  const points = [];
  for (let t = 0; t <= ms; t += 8) {
    const s = t / 1000;
    points.push({ t, x: 200 + seed * 37 + s * 150 + Math.sin(s * 9 + seed) * 18, y: 300 + Math.cos(s * 7 + seed) * 22 + (seed % 5) * 60 });
  }
  return points;
}

export class Metrics {
  constructor() {
    this.sent = {};
    this.recv = {};
    this.presenceSent = 0;
    this.presenceRecv = 0;
    this.latency = [];
    this.errors = [];
    this.joinMs = [];
    this.rejoins = 0;
  }
  add(other) {
    for (const [k, v] of Object.entries(other.sent)) this.sent[k] = (this.sent[k] ?? 0) + v;
    for (const [k, v] of Object.entries(other.recv)) this.recv[k] = (this.recv[k] ?? 0) + v;
    this.presenceSent += other.presenceSent;
    this.presenceRecv += other.presenceRecv;
    this.latency.push(...other.latency);
    this.errors.push(...other.errors);
    this.joinMs.push(...other.joinMs);
  }
}

export class Bot {
  /**
   * @param {{ env, token, userId, label, topic, role: "owner" | "editor" | "viewer", drawer: boolean, seed: number }} o
   */
  constructor(o) {
    Object.assign(this, o);
    this.deviceId = hex16();
    this.key = `${o.userId}:${this.deviceId}`;
    this.metrics = new Metrics();
    // Without `accessToken`, a socket reconnect re-reads the token from the (empty) auth
    // session and rejoins as anon, which RLS refuses ("Unauthorized ... read").
    this.client = createClient(o.env.API_URL, o.env.ANON_KEY, { accessToken: async () => o.token, auth: { autoRefreshToken: false, persistSession: false } });
    this.client.realtime.setAuth(o.token);
    this.channel = null;
    this.joined = false;
    this.others = 0;
    this.stroke = null;
    this.nextStrokeAt = Infinity;
    this.moving = false;
    this.seq = 0;
    this.patchTimers = new Set();
  }

  get canBroadcast() {
    return this.role !== "viewer";
  }

  /** Join the channel and track the presence entry; resolves with the status. */
  join() {
    const started = Date.now();
    const channel = this.client.channel(this.topic, {
      config: { broadcast: { ack: false, self: false }, presence: { key: this.key }, private: true },
    });
    this.channel = channel;
    channel.on("broadcast", { event: "*" }, ({ event, payload }) => {
      this.metrics.recv[event] = (this.metrics.recv[event] ?? 0) + 1;
      if (payload && typeof payload.lt === "number") this.metrics.latency.push(Date.now() - payload.lt);
    });
    channel.on("presence", { event: "sync" }, () => {
      this.metrics.presenceRecv += 1;
      this.others = Math.max(0, Object.keys(channel.presenceState()).length - 1);
      this.gate();
    });
    return new Promise((resolve) => {
      let done = false;
      // A join that never reports back counts as refused instead of hanging the run.
      const timeout = setTimeout(() => {
        if (done) return;
        done = true;
        this.metrics.errors.push("JOIN_TIMEOUT");
        resolve("JOIN_TIMEOUT");
      }, 20_000);
      channel.subscribe((status, error) => {
        if (status === "SUBSCRIBED") {
          clearTimeout(timeout);
          if (done && this.everJoined) this.metrics.rejoins += 1;
          this.everJoined = true;
          this.joined = true;
          if (!done) this.metrics.joinMs.push(Date.now() - started);
          done = true;
          this.metrics.presenceSent += 1;
          void channel
            .track({ colourIndex: 0, device: "web", deviceId: this.deviceId, displayName: this.label, editingTextId: null, following: null, role: this.role, since: Date.now(), tool: "draw", userId: this.userId, v: 1 })
            .catch(() => {});
          this.gate();
          resolve(status);
        } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT" || status === "CLOSED") {
          this.joined = false;
          if (status !== "CLOSED" || !this.leaving) this.metrics.errors.push(`${status}${error ? `: ${error.message}` : ""}`);
          if (process.env.LT_DEBUG) console.log(`[${new Date().toISOString()}] ${this.label} ${status} done=${done} leaving=${this.leaving} ${error?.message ?? ""}`);
          this.gate();
          if (!done) {
            clearTimeout(timeout);
            resolve(`${status}${error ? `: ${error.message}` : ""}`);
          }
          done = true;
        }
      });
    });
  }

  /** The app's senders over this channel, all through one bucket. */
  arm() {
    const raw = (event, payload) => {
      if (!this.channel || !this.joined) return;
      this.metrics.sent[event] = (this.metrics.sent[event] ?? 0) + 1;
      void this.channel.send({ event, payload: { ...payload, lt: Date.now() }, type: "broadcast" }).catch(() => this.metrics.errors.push(`send ${event}`));
    };
    this.sends = new DeviceSends(raw, TUNING);
    this.live = new LiveSender(this.key, { now: (m) => this.sends.now("live", m), queued: (m) => this.sends.queued("live", m) }, () => TUNING);
    this.cursor = new CursorSender(this.key, (m) => void this.sends.now("cursor", m), () => TUNING);
    this.patches = new PatchBroadcaster((p) => raw("patch", p), () => TUNING, this.sends.bucket);
    this.cursor.camera({ h: 1024, w: 1366, x: 0, y: 0 });
    this.gate();
  }

  gate() {
    if (!this.live) return;
    const others = this.others;
    this.live.setGate(this.canBroadcast && others > 0 && this.joined);
    this.cursor.setGate({ canBroadcast: this.canBroadcast, drawing: this.live.streaming, others, room: others + 1, visible: true });
  }

  /** Start behaving: drawers draw with a 40 % duty cycle; editors move their pointer 20 % of the time. */
  start(now) {
    this.t0 = now;
    this.nextStrokeAt = this.drawer ? now + 300 + (this.seed % 7) * 150 : Infinity;
    this.moveUntil = 0;
    this.nextMoveAt = now + 1000 + (this.seed % 5) * 700;
  }

  /** One global tick. */
  tick(now) {
    if (!this.live || !this.canBroadcast) return;
    if (this.stroke) {
      const { points, path, started } = this.stroke;
      while (this.stroke.next < path.length && path[this.stroke.next].t <= now - started) points.push(path[this.stroke.next++]);
      const tip = points[points.length - 1];
      this.live.update({ kind: "freehand", points }, { hover: false, x: tip.x, y: tip.y });
      if (this.stroke.next >= path.length) this.endStroke(now);
      return;
    }
    if (now >= this.nextStrokeAt) {
      const ms = 1500 + ((this.seed * 7919 + this.seq * 104729) % 1000);
      const path = trace(this.seed + this.seq, ms);
      const id = hex16();
      this.stroke = { id, ms, next: 1, path, points: [path[0]], started: now };
      this.live.start(id, { brush: "pen", color: "#ffffff", fill: null, opacity: 1, width: 2 }, { kind: "freehand", points: this.stroke.points }, { hover: false, x: path[0].x, y: path[0].y });
      this.gate();
      return;
    }
    // Pointer moves while not drawing (cursor; 2 s of every 10 s).
    if (now >= this.nextMoveAt) {
      this.moveUntil = now + 2000;
      this.nextMoveAt = now + 10_000;
    }
    if (now < this.moveUntil) {
      const s = (now - this.t0) / 1000;
      const x = 400 + Math.sin(s * 2 + this.seed) * 200;
      const y = 300 + Math.cos(s * 1.3 + this.seed) * 150;
      this.cursor.pointer({ x, y }, { x, y }, null);
    }
  }

  endStroke(now) {
    const { ms, points } = this.stroke;
    this.stroke = null;
    this.live.end("commit");
    this.gate();
    // The outbox saves LIVE_UPLOAD_MS after the change (others present), then the patch is broadcast (≤ 1 per 2 s).
    const body = Buffer.from(new Uint8Array(40 + points.length * 3)).toString("base64");
    const timer = setTimeout(() => {
      this.patchTimers.delete(timer);
      this.patches?.stored(++this.seq, body);
    }, TUNING.LIVE_UPLOAD_MS);
    this.patchTimers.add(timer);
    // 40 % duty: the pause is 1.5 × the stroke.
    this.nextStrokeAt = now + ms * 1.5;
  }

  stop() {
    this.stroke = null;
    this.nextStrokeAt = Infinity;
    this.moveUntil = 0;
    this.nextMoveAt = Infinity;
    for (const timer of this.patchTimers) clearTimeout(timer);
    this.patchTimers.clear();
    this.live?.dispose();
    this.cursor?.dispose();
    this.patches?.dispose();
    this.sends?.dispose();
  }

  /** Drop the channel (a network loss or leaving the board). */
  async drop() {
    this.leaving = true;
    this.joined = false;
    const channel = this.channel;
    this.channel = null;
    if (channel) await this.client.removeChannel(channel).catch(() => {});
    this.leaving = false;
  }

  async close() {
    this.stop();
    await this.drop();
    this.client.realtime.disconnect();
  }
}
