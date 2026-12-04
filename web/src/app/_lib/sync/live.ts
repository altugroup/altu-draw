// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point, Stroke, StrokeGeometry } from "../board/types";
import type { Tip } from "./presence";
import { realClock, type Clock, type RealtimeTuning } from "./realtime";

/**
 * The stroke being drawn, streamed to the others on the board
 * (spec/collaboration.md §4.3 `live`, §6.3): `LiveSender` turns this
 * device's stroke in progress into `live` batches, `readLive` checks what
 * arrives, and `GhostStrokes` plays other people's strokes back as ghosts.
 * No I/O; the live board (`store/liveBoard.ts`) drives them, the engine
 * draws the ghosts. Vectors: `realtime.liveBatches`, `realtime.tokenBucket`
 * (fixtures/logic/merge/) and `presence.ghostSchedule` (fixtures/logic/presence/).
 */

export type LiveStyle = { brush: "pen" | "highlighter"; color: string; fill: string | null; opacity: number; width: number };
/** `[x, y, t]`: board units (1/1000), ms since the stroke's `t0`. */
export type LivePoint = [number, number, number];
export type LiveEnd = false | "commit" | "abandon";

export type LiveMessage = {
  end: LiveEnd;
  id: string;
  /** The sender's presence key `<userId>:<deviceId>` (as on `cursor`, phase-2 notes). */
  key: string;
  n: number;
  points: LivePoint[];
  shape: StrokeGeometry | null;
  style: LiveStyle;
  /** The sender's clock at the stroke's first point; batch 0 only. */
  t0?: number;
  tip: Tip | null;
  v: 1;
};

const round3 = (value: number) => Math.round(value * 1000) / 1000;
const roundPoint = (point: Point): Point => ({ x: round3(point.x), y: round3(point.y) });

/** A geometry with every coordinate rounded to 1/1000 (§4.3). */
export function roundGeometry(geometry: StrokeGeometry): StrokeGeometry {
  switch (geometry.kind) {
    case "freehand":
    case "polygon":
      return { kind: geometry.kind, points: geometry.points.map(roundPoint) } as StrokeGeometry;
    case "line":
      return { from: roundPoint(geometry.from), kind: "line", to: roundPoint(geometry.to) };
    case "square":
      return { kind: "square", side: round3(geometry.side), x: round3(geometry.x), y: round3(geometry.y) };
    case "circle":
      return { cx: round3(geometry.cx), cy: round3(geometry.cy), kind: "circle", r: round3(geometry.r) };
    case "triangle":
      return { h: round3(geometry.h), kind: "triangle", w: round3(geometry.w), x: round3(geometry.x), y: round3(geometry.y) };
    case "rightTriangle":
      return { kind: "rightTriangle", x0: round3(geometry.x0), x1: round3(geometry.x1), y0: round3(geometry.y0), y1: round3(geometry.y1) };
  }
}

/** The `style` of a stroke. */
export const liveStyleOf = (stroke: Pick<Stroke, "brush" | "color" | "fill" | "opacity" | "width">): LiveStyle => ({
  brush: stroke.brush,
  color: stroke.color,
  fill: stroke.fill ?? null,
  opacity: stroke.opacity,
  width: stroke.width,
});

// ── Sending (§4.3) ──────────────────────────────────────────────────────

/** How `live` leaves the device: `now` through the shared bucket (false: no token), `queued` waits for one. */
export type LiveSends = { now(message: LiveMessage): boolean; queued(message: LiveMessage): void };

type Outgoing = {
  geometry: StrokeGeometry | null;
  id: string;
  /** Batches sent so far. */
  n: number;
  /** The last `shape` sent, as JSON (rounded). */
  sentShape: string | null;
  /** Freehand points already sent. */
  sentPoints: number;
  style: LiveStyle;
  t0: number;
  /** When the last batch was due (sent or not). */
  tickAt: number;
  /** Per freehand point: ms since t0 when this device first saw it. */
  times: number[];
  tip: Tip | null;
};

/**
 * The `live` batches of this device's stroke in progress: every
 * `LIVE_BATCH_MS` on a grid from the stroke's start (the first one
 * `LIVE_BATCH_MS` after it), only when something changed, at most
 * `LIVE_MAX_POINTS` points (the rest wait), only while the gate is open
 * and `live_strokes` is on. A stroke that ends before its first batch went
 * sends nothing: the patch alone draws it. A stroke that sent batches ends
 * with `end: "commit"` or `"abandon"` (points empty), which waits for a
 * token. When the bucket is empty at a batch, its points wait for the next.
 */
export class LiveSender {
  private stroke: Outgoing | null = null;
  private timer: unknown = null;
  private open = false;

  constructor(
    private readonly key: string,
    private readonly sends: LiveSends,
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  /** Others present, visible, may broadcast, in the live set, joined (§4.3). */
  setGate(open: boolean) {
    this.open = open;
    if (!this.allowed()) this.cancelTimer();
    else this.schedule();
  }

  private allowed() {
    return this.open && this.tuning().live_strokes;
  }

  /** A stroke is in progress and streamed: the cursor rides in `live`, no `cursor` is sent (§4.3). */
  get streaming(): boolean {
    return this.stroke !== null && this.allowed();
  }

  /** The stroke started (its first point is in `geometry`, or null for a shape with no size yet). */
  start(id: string, style: LiveStyle, geometry: StrokeGeometry | null, tip: Tip | null) {
    this.cancelTimer();
    const t0 = this.clock.now();
    this.stroke = { geometry: null, id, n: 0, sentPoints: 0, sentShape: null, style, t0, tickAt: t0, times: [], tip };
    this.update(geometry, tip);
  }

  /** The stroke changed: its whole current geometry (freehand points grow in place) and the tip. */
  update(geometry: StrokeGeometry | null, tip: Tip | null) {
    const stroke = this.stroke;
    if (!stroke) return;
    stroke.geometry = geometry;
    stroke.tip = tip;
    if (geometry?.kind === "freehand") {
      const at = Math.round(this.clock.now() - stroke.t0);
      while (stroke.times.length < geometry.points.length) stroke.times.push(at);
    }
    this.schedule();
  }

  /** The stroke ended: committed, or dropped (palm, second finger, Escape, a tap that stores nothing). */
  end(how: "commit" | "abandon") {
    const stroke = this.stroke;
    this.cancelTimer();
    this.stroke = null;
    if (!stroke || stroke.n === 0 || !this.allowed()) return;
    this.sends.queued(this.message(stroke, how, [], null));
  }

  private shapeOf(stroke: Outgoing): StrokeGeometry | null {
    return stroke.geometry && stroke.geometry.kind !== "freehand" ? roundGeometry(stroke.geometry) : null;
  }

  private changed(stroke: Outgoing): boolean {
    const geometry = stroke.geometry;
    if (!geometry) return false;
    if (geometry.kind === "freehand") return geometry.points.length > stroke.sentPoints;
    return JSON.stringify(this.shapeOf(stroke)) !== stroke.sentShape;
  }

  private schedule() {
    const stroke = this.stroke;
    if (!stroke || this.timer !== null || !this.allowed() || !this.changed(stroke)) return;
    const batch = Math.max(1, this.tuning().LIVE_BATCH_MS);
    const now = this.clock.now();
    let due = Math.max(stroke.t0 + batch, stroke.tickAt + batch);
    if (due < now) due = stroke.t0 + Math.ceil((now - stroke.t0) / batch) * batch;
    this.timer = this.clock.later(() => {
      this.timer = null;
      this.tick(due);
    }, due - now);
  }

  private tick(due: number) {
    const stroke = this.stroke;
    if (!stroke || !this.allowed()) return;
    stroke.tickAt = due;
    if (!this.changed(stroke)) return;
    const geometry = stroke.geometry!;
    let points: LivePoint[] = [];
    let shape: StrokeGeometry | null = null;
    let next = stroke.sentPoints;
    if (geometry.kind === "freehand") {
      next = Math.min(geometry.points.length, stroke.sentPoints + Math.max(1, Math.floor(this.tuning().LIVE_MAX_POINTS)));
      points = [];
      for (let i = stroke.sentPoints; i < next; i += 1) {
        const point = geometry.points[i];
        points.push([round3(point.x), round3(point.y), stroke.times[i] ?? 0]);
      }
    } else {
      shape = this.shapeOf(stroke);
    }
    if (this.sends.now(this.message(stroke, false, points, shape))) {
      stroke.n += 1;
      stroke.sentPoints = next;
      if (shape) stroke.sentShape = JSON.stringify(shape);
    }
    // Points left over (the cap, or no token) go with the next batch.
    this.schedule();
  }

  private message(stroke: Outgoing, end: LiveEnd, points: LivePoint[], shape: StrokeGeometry | null): LiveMessage {
    const tip = stroke.tip ? { hover: stroke.tip.hover, x: round3(stroke.tip.x), y: round3(stroke.tip.y) } : null;
    return {
      end,
      id: stroke.id,
      key: this.key,
      n: stroke.n,
      points,
      shape,
      style: stroke.style,
      ...(stroke.n === 0 ? { t0: stroke.t0 } : {}),
      tip,
      v: 1,
    };
  }

  private cancelTimer() {
    if (this.timer !== null) this.clock.clear(this.timer);
    this.timer = null;
  }

  dispose() {
    this.cancelTimer();
    this.stroke = null;
  }
}

// ── Reading (§4.3) ──────────────────────────────────────────────────────

const finite = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);
const isPoint = (value: unknown): value is Point =>
  !!value && typeof value === "object" && finite((value as Point).x) && finite((value as Point).y);
const ID = /^[0-9a-f]{16}$/;
/** More points than any sender puts in one batch is not a batch. */
const MAX_READ_POINTS = 4096;

function readShape(value: unknown): StrokeGeometry | null | undefined {
  if (value === null) return null;
  if (!value || typeof value !== "object") return undefined;
  const g = value as Record<string, unknown>;
  const all = (...keys: string[]) => keys.every((key) => finite(g[key]));
  switch (g.kind) {
    case "line":
      return isPoint(g.from) && isPoint(g.to) ? { from: { x: g.from.x, y: g.from.y }, kind: "line", to: { x: g.to.x, y: g.to.y } } : undefined;
    case "square":
      return all("x", "y", "side") && (g.side as number) > 0 ? { kind: "square", side: g.side as number, x: g.x as number, y: g.y as number } : undefined;
    case "circle":
      return all("cx", "cy", "r") && (g.r as number) > 0 ? { cx: g.cx as number, cy: g.cy as number, kind: "circle", r: g.r as number } : undefined;
    case "triangle":
      return all("x", "y", "w", "h") ? { h: g.h as number, kind: "triangle", w: g.w as number, x: g.x as number, y: g.y as number } : undefined;
    case "rightTriangle":
      return all("x0", "y0", "x1", "y1") ? { kind: "rightTriangle", x0: g.x0 as number, x1: g.x1 as number, y0: g.y0 as number, y1: g.y1 as number } : undefined;
    case "polygon":
      return Array.isArray(g.points) && g.points.length >= 3 && g.points.length <= MAX_READ_POINTS && g.points.every(isPoint)
        ? { kind: "polygon", points: (g.points as Point[]).map((p) => ({ x: p.x, y: p.y })) }
        : undefined;
    default:
      return undefined;
  }
}

/** A `live` payload this version understands, or null. */
export function readLive(payload: unknown): LiveMessage | null {
  if (!payload || typeof payload !== "object") return null;
  const m = payload as Record<string, unknown>;
  if (m.v !== 1 || typeof m.key !== "string" || typeof m.id !== "string" || !ID.test(m.id)) return null;
  if (!Number.isSafeInteger(m.n) || (m.n as number) < 0) return null;
  if (m.t0 !== undefined && !finite(m.t0)) return null;
  if (m.end !== false && m.end !== "commit" && m.end !== "abandon") return null;
  const style = m.style as Record<string, unknown> | null;
  if (!style || typeof style !== "object") return null;
  if ((style.brush !== "pen" && style.brush !== "highlighter") || typeof style.color !== "string") return null;
  if (!finite(style.opacity) || !finite(style.width) || style.width <= 0) return null;
  if (style.fill !== null && style.fill !== undefined && typeof style.fill !== "string") return null;
  const shape = readShape(m.shape ?? null);
  if (shape === undefined) return null;
  if (!Array.isArray(m.points) || m.points.length > MAX_READ_POINTS) return null;
  const points: LivePoint[] = [];
  for (const point of m.points) {
    if (!Array.isArray(point) || point.length !== 3 || !point.every(finite)) return null;
    points.push([point[0], point[1], point[2]]);
  }
  let tip: Tip | null = null;
  if (m.tip !== null && m.tip !== undefined) {
    const t = m.tip as Record<string, unknown>;
    if (typeof m.tip !== "object" || !finite(t.x) || !finite(t.y) || typeof t.hover !== "boolean") return null;
    tip = { hover: t.hover, x: t.x, y: t.y };
  }
  return {
    end: m.end,
    id: m.id,
    key: m.key,
    n: m.n as number,
    points,
    shape,
    style: { brush: style.brush, color: style.color, fill: (style.fill as string | null | undefined) ?? null, opacity: style.opacity, width: style.width },
    ...(m.t0 !== undefined ? { t0: m.t0 as number } : {}),
    tip,
    v: 1,
  };
}

// ── Ghost strokes (§6.3) ────────────────────────────────────────────────

type Ghost = {
  /** Local time point t = 0 plays at, before the playback lag. */
  a0: number;
  /** Local due time of each point. */
  dues: number[];
  id: string;
  key: string;
  /** Local time of the last message. */
  lastAt: number;
  lastN: number;
  points: Point[];
  /** Shapes in arrival order with the local time each replaces the drawing. */
  shapes: { due: number; shape: StrokeGeometry }[];
  /** What is drawn now: the points shown, or the shape index shown (−1: none). */
  shown: { points: number; shape: number };
  stroke: Stroke | null;
  style: LiveStyle;
};

function ghostStroke(ghost: Ghost, geometry: StrokeGeometry): Stroke {
  const { brush, color, fill, opacity, width } = ghost.style;
  const stroke: Stroke = { brush, color, geometry, id: ghost.id, opacity, width };
  if (fill) stroke.fill = fill;
  return stroke;
}

/**
 * Other people's strokes in progress, played back as ghosts. A ghost is
 * keyed by the message's `id`; batch 0 creates it, later batches append
 * points or replace the shape; a batch for an unknown id with n > 0 starts
 * one from that batch. A point with time t is drawn at
 * `a0 + t + (LIVE_PLAYBACK_DELAY_MS − LIVE_BATCH_MS)`, `a0` being the local
 * time batch 0 arrived (for a ghost started from a later batch: its arrival
 * minus its first point's t); a shape at its batch's arrival plus the same
 * lag. A ghost goes when a record with its id is merged, at once on
 * `end: "abandon"`, and `GHOST_TIMEOUT_MS` after its last message.
 * Render only: never a board item.
 */
export class GhostStrokes {
  private readonly ghosts = new Map<string, Ghost>();
  private drawn: Stroke[] = [];

  constructor(
    private readonly tuning: () => RealtimeTuning,
    private readonly clock: Clock = realClock
  ) {}

  get size(): number {
    return this.ghosts.size;
  }

  /** A `live` message from someone in presence (the caller checks `key`). */
  receive(message: LiveMessage) {
    const now = this.clock.now();
    const tuning = this.tuning();
    const lag = Math.max(0, tuning.LIVE_PLAYBACK_DELAY_MS - tuning.LIVE_BATCH_MS);
    let ghost = this.ghosts.get(message.id);
    if (message.end === "abandon") {
      if (ghost && ghost.key === message.key) this.ghosts.delete(message.id);
      return;
    }
    if (ghost && ghost.key !== message.key) return;
    if (!ghost) {
      if (message.end === "commit") return;
      const first = message.n === 0 ? 0 : (message.points[0]?.[2] ?? 0);
      ghost = {
        a0: now - first,
        dues: [],
        id: message.id,
        key: message.key,
        lastAt: now,
        lastN: -1,
        points: [],
        shapes: [],
        shown: { points: 0, shape: -1 },
        stroke: null,
        style: message.style,
      };
      this.ghosts.set(message.id, ghost);
    } else if (message.n <= ghost.lastN) {
      return;
    }
    ghost.lastAt = now;
    ghost.lastN = message.n;
    ghost.style = message.style;
    if (message.end === "commit") return;
    for (const [x, y, t] of message.points) {
      ghost.points.push({ x, y });
      ghost.dues.push(ghost.a0 + t + lag);
    }
    if (message.shape) ghost.shapes.push({ due: now + lag, shape: message.shape });
  }

  /** Records with these ids were merged (won or not): their ghosts go. Returns whether any went. */
  merged(ids: Iterable<string>): boolean {
    let gone = false;
    for (const id of ids) if (this.ghosts.delete(id)) gone = true;
    if (gone) this.drawn = this.drawn.filter((stroke) => this.ghosts.has(stroke.id));
    return gone;
  }

  /** Remove every ghost (the channel was left). */
  clear() {
    this.ghosts.clear();
    this.drawn = [];
  }

  /**
   * Move playback to `now`: ghosts past `GHOST_TIMEOUT_MS` go, each shows
   * what is due. Returns whether what is drawn changed.
   */
  tick(now = this.clock.now()): boolean {
    const timeout = this.tuning().GHOST_TIMEOUT_MS;
    let changed = false;
    const drawn: Stroke[] = [];
    for (const ghost of [...this.ghosts.values()]) {
      if (now - ghost.lastAt >= timeout) {
        this.ghosts.delete(ghost.id);
        changed = true;
        continue;
      }
      let shape = -1;
      for (let i = ghost.shapes.length - 1; i >= 0; i -= 1) {
        if (ghost.shapes[i].due <= now) {
          shape = i;
          break;
        }
      }
      let count = shape >= 0 ? 0 : ghost.shown.points;
      if (shape < 0) while (count < ghost.dues.length && ghost.dues[count] <= now) count += 1;
      if (shape !== ghost.shown.shape || count !== ghost.shown.points || !ghost.stroke) {
        const geometry: StrokeGeometry | null =
          shape >= 0 ? ghost.shapes[shape].shape : count > 0 ? { kind: "freehand", points: ghost.points.slice(0, count) } : null;
        const before = ghost.stroke;
        ghost.stroke = geometry ? ghostStroke(ghost, geometry) : null;
        ghost.shown = { points: count, shape };
        if (before !== null || ghost.stroke !== null) changed = true;
      }
      if (ghost.stroke) drawn.push(ghost.stroke);
    }
    if (changed || drawn.length !== this.drawn.length) this.drawn = drawn;
    return changed;
  }

  /** Whether some ghost still has points or a shape to come at a later time than `now`. */
  playing(now = this.clock.now()): boolean {
    for (const ghost of this.ghosts.values()) {
      if (ghost.dues.length > 0 && ghost.dues[ghost.dues.length - 1] > now) return true;
      if (ghost.shapes.length > 0 && ghost.shapes[ghost.shapes.length - 1].due > now) return true;
    }
    return false;
  }

  /** The ghosts as drawn at the last `tick`, oldest first. */
  strokes(): readonly Stroke[] {
    return this.drawn;
  }
}
