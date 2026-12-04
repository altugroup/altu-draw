// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point } from "../types";

/**
 * Pan momentum and the soft start of a finger pan (spec §2.2.1).
 *
 * Pure maths and a small clock-free state machine: the caller passes every
 * time in milliseconds (event and frame timestamps on one time base) and
 * applies the returned screen-px displacement to the camera.
 *
 * Velocities are in screen px per millisecond.
 */

export const MOMENTUM = {
  /** The velocity at release is measured over the samples of this last stretch. */
  SAMPLE_WINDOW_MS: 80,
  /** A finger that has not moved for this long before lifting was held still: no glide. */
  STILL_MS: 40,
  /** Slower releases stop where they are (precise pans). 0.25 px/ms = 250 px/s. */
  MIN_RELEASE_SPEED: 0.25,
  /** Faster releases are clamped to this (a glitchy sample cannot fling the board away). */
  MAX_RELEASE_SPEED: 8,
  /** Velocity kept per millisecond: v(t) = v₀ × 0.998^t, as UIScrollView's normal rate. */
  DECAY_PER_MS: 0.998,
  /** The glide ends once slower than this. 0.02 px/ms = 20 px/s. */
  STOP_SPEED: 0.02,
  /** A finger pan's soft start: up to this total movement the board follows more gently. */
  EASE_IN_PX: 10,
  /** How fast the board follows at the very start of the soft start (1 = one-to-one). */
  EASE_IN_GAIN: 0.5,
} as const;

export type PanSample = { t: number; x: number; y: number };

const ZERO: Point = { x: 0, y: 0 };

/**
 * The pointer's velocity at `releaseAt`: the movement between the oldest and
 * the newest sample of the last `SAMPLE_WINDOW_MS`, over the time between
 * them. Zero when the pointer was held still for `STILL_MS` before release,
 * or when the window holds fewer than two samples at different times.
 * `samples` are oldest first.
 */
export function releaseVelocity(samples: readonly PanSample[], releaseAt: number): Point {
  const last = samples.at(-1);
  if (!last || releaseAt - last.t > MOMENTUM.STILL_MS) return ZERO;
  const first = samples.find((s) => s.t >= releaseAt - MOMENTUM.SAMPLE_WINDOW_MS);
  if (!first) return ZERO;
  const dt = last.t - first.t;
  if (!(dt > 0)) return ZERO;
  return { x: (last.x - first.x) / dt, y: (last.y - first.y) / dt };
}

/**
 * The velocity a glide starts with, or null when the release is too slow to
 * glide (below `MIN_RELEASE_SPEED`, or not finite). Faster than
 * `MAX_RELEASE_SPEED` keeps its direction at that speed.
 */
export function glideStart(velocity: Point): Point | null {
  const speed = Math.hypot(velocity.x, velocity.y);
  if (!Number.isFinite(speed) || speed < MOMENTUM.MIN_RELEASE_SPEED) return null;
  if (speed <= MOMENTUM.MAX_RELEASE_SPEED) return velocity;
  const k = MOMENTUM.MAX_RELEASE_SPEED / speed;
  return { x: velocity.x * k, y: velocity.y * k };
}

/**
 * One step of a glide over `dtMs`: exponential decay v(t) = v × r^t with
 * r = `DECAY_PER_MS`, and the exact distance it covers, v × (r^dt − 1) / ln r,
 * so the path does not depend on the frame rate. `velocity` is null when the
 * glide has ended (slower than `STOP_SPEED` after the step). A step of zero
 * or negative length moves nothing.
 */
export function momentumStep(velocity: Point, dtMs: number): { dx: number; dy: number; velocity: Point | null } {
  const r = MOMENTUM.DECAY_PER_MS;
  if (!(dtMs > 0)) {
    return { dx: 0, dy: 0, velocity: Math.hypot(velocity.x, velocity.y) < MOMENTUM.STOP_SPEED ? null : velocity };
  }
  const dt = dtMs;
  const decay = r ** dt;
  const travel = (decay - 1) / Math.log(r);
  const next = { x: velocity.x * decay, y: velocity.y * decay };
  return {
    dx: velocity.x * travel,
    dy: velocity.y * travel,
    velocity: Math.hypot(next.x, next.y) < MOMENTUM.STOP_SPEED ? null : next,
  };
}

/** The whole distance a glide starting at `velocity` covers (no stop speed): |v| / −ln r. */
export const glideDistance = (velocity: Point) => Math.hypot(velocity.x, velocity.y) / -Math.log(MOMENTUM.DECAY_PER_MS);

/**
 * A finger pan's soft start: the camera moves by `easeInPan(movement)`
 * instead of the raw movement since the pan began. Below `EASE_IN_PX` the
 * length is eased by the cubic g(s) = R(a u³ + b u² + k u), u = s/R, with
 * k = `EASE_IN_GAIN`, a = k − 1, b = 2(1 − k): g(0) = 0, g′(0) = k, g(R) = R,
 * g′(R) = 1, rising all the way. From `EASE_IN_PX` on, the board follows
 * one-to-one again. The direction is kept. With R = 10 and k = 0.5 the board
 * trails the finger by at most 0.74 px.
 */
export function easeInPan(dx: number, dy: number): Point {
  const s = Math.hypot(dx, dy);
  const R = MOMENTUM.EASE_IN_PX;
  if (!(s < R) || s === 0) return { x: dx, y: dy };
  const k = MOMENTUM.EASE_IN_GAIN;
  const u = s / R;
  const eased = R * ((k - 1) * u * u * u + 2 * (1 - k) * u * u + k * u);
  const f = eased / s;
  return { x: dx * f, y: dy * f };
}

/**
 * One pan's momentum: `track` the pointer while it pans, `release` when it
 * lifts, then call `frame` on every display frame and move the camera by
 * what it returns, until it returns null. `stop` ends a glide at once (a new
 * touch, a pen, the wheel, the camera moved by something else).
 */
export class PanMomentum {
  private samples: PanSample[] = [];
  private velocity: Point | null = null;
  private lastAt = 0;

  get gliding() {
    return this.velocity !== null;
  }

  /** A pan sample: the pointer at `position` at time `t`. */
  track(t: number, position: Point) {
    this.samples.push({ t, x: position.x, y: position.y });
    // Keep only what the window can still use (plus the one before it).
    const from = t - MOMENTUM.SAMPLE_WINDOW_MS;
    let drop = 0;
    while (drop < this.samples.length - 1 && this.samples[drop + 1].t < from) drop++;
    if (drop > 0) this.samples.splice(0, drop);
  }

  /** Forget the samples (a new pan, a pinch). */
  clear() {
    this.samples = [];
  }

  /** The pan ended at `t`. Returns whether a glide started. */
  release(t: number): boolean {
    this.velocity = glideStart(releaseVelocity(this.samples, t));
    this.lastAt = t;
    this.samples = [];
    return this.velocity !== null;
  }

  /** Advance the glide to time `t`. The displacement to apply, or null when not gliding. */
  frame(t: number): Point | null {
    if (!this.velocity) return null;
    const step = momentumStep(this.velocity, t - this.lastAt);
    this.lastAt = Math.max(this.lastAt, t);
    this.velocity = step.velocity;
    return { x: step.dx, y: step.dy };
  }

  /** End any glide now and forget the samples. */
  stop() {
    this.velocity = null;
    this.samples = [];
  }
}
