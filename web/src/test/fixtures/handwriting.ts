// SPDX-License-Identifier: AGPL-3.0-or-later

import { MIN_SAMPLE_SPACING_PX } from "../../app/_lib/board/input/strokeCapture";
import type { Point } from "../../app/_lib/board/types";
import type { Rng } from "./rng";

/**
 * Synthetic handwriting for the sample boards. The letters are not real
 * letters; the statistics are what matters: stroke lengths, pen speed,
 * sample spacing and sub-pixel positions like an Apple Pencil's, pushed
 * through the same camera maths and spacing rule as the engine's
 * `StrokeCapture`.
 */

export type Camera = { x: number; y: number; zoom: number };

/** Screen samples → the board points the engine would keep (spec §6.2). */
export function captureFreehand(screen: Point[], camera: Camera): Point[] {
  const minGap = MIN_SAMPLE_SPACING_PX / camera.zoom;
  const kept: Point[] = [];
  for (const sample of screen) {
    const point = { x: (sample.x - camera.x) / camera.zoom, y: (sample.y - camera.y) / camera.zoom };
    const last = kept[kept.length - 1];
    if (!last || Math.hypot(point.x - last.x, point.y - last.y) >= minGap) kept.push(point);
  }
  return kept;
}

/** A dense Catmull-Rom curve through the control points (~0.05 px steps). */
function curve(control: Point[]): Point[] {
  if (control.length < 2) return control.map((p) => ({ ...p }));
  const out: Point[] = [];
  const at = (i: number) => control[Math.min(control.length - 1, Math.max(0, i))];
  for (let i = 0; i < control.length - 1; i += 1) {
    const p0 = at(i - 1), p1 = at(i), p2 = at(i + 1), p3 = at(i + 2);
    const steps = Math.max(8, Math.ceil(Math.hypot(p2.x - p1.x, p2.y - p1.y) / 0.05));
    for (let s = 0; s < steps; s += 1) {
      const t = s / steps;
      const t2 = t * t, t3 = t2 * t;
      out.push({
        x: 0.5 * (2 * p1.x + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3),
        y: 0.5 * (2 * p1.y + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3),
      });
    }
  }
  out.push({ ...control[control.length - 1] });
  return out;
}

/**
 * The pen moving along `dense` at a wandering speed, reported 240 times a
 * second (coalesced Pencil events), with a little sensor noise.
 */
export function penSamples(rng: Rng, dense: Point[], speedPx = rng.range(150, 380)): Point[] {
  const samples: Point[] = [{ ...dense[0] }];
  let phase = rng.range(0, 6.28);
  let carried = 0;
  let step = speedPx / 240;
  for (let i = 1; i < dense.length; i += 1) {
    carried += Math.hypot(dense[i].x - dense[i - 1].x, dense[i].y - dense[i - 1].y);
    if (carried >= step) {
      samples.push({ x: dense[i].x + rng.range(-0.04, 0.04), y: dense[i].y + rng.range(-0.04, 0.04) });
      carried = 0;
      phase += 0.35;
      step = (speedPx / 240) * (0.75 + 0.45 * Math.sin(phase) + rng.range(-0.1, 0.1));
    }
  }
  return samples;
}

/** One pen stroke along straight edges between the corners, as screen samples. */
export function penPolyline(rng: Rng, corners: Point[], speedPx?: number): Point[] {
  const dense: Point[] = [];
  for (let i = 0; i < corners.length - 1; i += 1) {
    const a = corners[i], b = corners[i + 1];
    const steps = Math.max(1, Math.ceil(Math.hypot(b.x - a.x, b.y - a.y) / 0.05));
    for (let s = 0; s < steps; s += 1) dense.push({ x: a.x + ((b.x - a.x) * s) / steps, y: a.y + ((b.y - a.y) * s) / steps });
  }
  dense.push({ ...corners[corners.length - 1] });
  return penSamples(rng, dense, speedPx);
}

/** One pen stroke through the control points, as screen samples. */
export const penStroke = (rng: Rng, control: Point[], speedPx?: number) => penSamples(rng, curve(control), speedPx);

/**
 * A pseudo-word starting at (x, baseline): joined letter strokes, dots and
 * crossbars. `xh` is the x-height in screen px. Returns the screen strokes
 * and the word's width.
 */
export function writeWord(rng: Rng, x: number, baseline: number, xh: number, letters: number): { strokes: Point[][]; width: number } {
  const strokes: Point[][] = [];
  const extras: Point[][] = [];
  let cursor = x;
  let remaining = letters;
  while (remaining > 0) {
    const joined = Math.min(remaining, rng.int(1, 3));
    remaining -= joined;
    const control: Point[] = [{ x: cursor, y: baseline - xh * rng.range(0.2, 0.9) }];
    for (let l = 0; l < joined; l += 1) {
      const w = xh * rng.range(0.75, 1.25);
      const kind = rng.next();
      const top = kind < 0.2 ? -xh * rng.range(1.7, 2.1) : -xh * rng.range(0.9, 1.1);
      const bottom = kind > 0.85 ? xh * rng.range(0.6, 0.9) : rng.range(-0.08, 0.08) * xh;
      const humps = rng.int(1, 2);
      for (let h = 0; h < humps; h += 1) {
        const x0 = cursor + (w * h) / humps;
        const span = w / humps;
        control.push({ x: x0 + span * rng.range(0.15, 0.4), y: baseline + top * (h === 0 ? 1 : rng.range(0.5, 0.6)) });
        control.push({ x: x0 + span * rng.range(0.3, 0.7), y: baseline + bottom });
        if (rng.next() < 0.3) control.push({ x: x0 + span * rng.range(0.1, 0.5), y: baseline - xh * rng.range(0.3, 0.6) });
      }
      control.push({ x: cursor + w, y: baseline - xh * rng.range(0.05, 0.35) });
      if (rng.next() < 0.12) {
        // An i-dot: a tap, one sample.
        extras.push([{ x: cursor + w * 0.4 + rng.range(-1, 1), y: baseline - xh * rng.range(1.5, 1.8) }]);
      } else if (rng.next() < 0.1) {
        // A crossbar: a quick short dash.
        const y = baseline - xh * rng.range(1.0, 1.3);
        extras.push(penStroke(rng, [{ x: cursor + w * 0.1, y }, { x: cursor + w * 0.9, y: y + rng.range(-1, 1) }], rng.range(380, 620)));
      }
      cursor += w;
    }
    strokes.push(penStroke(rng, control));
    cursor += xh * rng.range(0.1, 0.3);
  }
  return { strokes: [...strokes, ...extras], width: cursor - x };
}

/**
 * Lines of pseudo-words filling a column, as screen strokes in the order
 * they were written.
 */
export function writeLines(
  rng: Rng,
  area: { left: number; lineHeight: number; lines: number; top: number; width: number; xh: number }
): Point[][] {
  const strokes: Point[][] = [];
  for (let line = 0; line < area.lines; line += 1) {
    let x = area.left + rng.range(0, 12);
    const baseline = area.top + line * area.lineHeight + rng.range(-1.5, 1.5);
    const drift = rng.range(-0.012, 0.012);
    // A short last line now and then, like the end of a paragraph.
    const right = area.left + area.width * (rng.next() < 0.15 ? rng.range(0.3, 0.7) : 1);
    for (;;) {
      const letters = rng.int(1, 9);
      const estimate = letters * area.xh * 1.15;
      if (x + estimate > right) break;
      const word = writeWord(rng, x, baseline + (x - area.left) * drift, area.xh, letters);
      strokes.push(...word.strokes);
      x += word.width + area.xh * rng.range(0.9, 1.5);
      if (rng.next() < 0.06) {
        // A full stop or comma.
        strokes.push([{ x: x - area.xh * 0.6, y: baseline + rng.range(-0.5, 0.5) }]);
      }
    }
  }
  return strokes;
}
