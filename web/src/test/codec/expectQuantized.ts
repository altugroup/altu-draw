// SPDX-License-Identifier: AGPL-3.0-or-later

import { expect } from "vitest";
import { canonicalColor, quantizeOpacity, strokePrecision, type CodecStroke } from "../../app/_lib/codec";
import { geometryNumbers, pow2 } from "../../app/_lib/codec/quantize";

/** `after` is `before` moved onto its grid: each number off by at most half a step. */
export function expectQuantized(before: CodecStroke, after: CodecStroke) {
  const precision = strokePrecision(before);
  const step = 1 / pow2(precision);
  expect(after.precision).toBe(precision);
  expect(after.geometry.kind).toBe(before.geometry.kind);
  const original = geometryNumbers(before.geometry);
  const decoded = geometryNumbers(after.geometry);
  expect(decoded.length).toBe(original.length);
  const limit = 1125899906842624 * step;
  for (let i = 0; i < original.length; i += 1) {
    // Saturated values aside, a size smaller than half a step becomes one step.
    if (Math.abs(original[i]) >= limit) expect(Math.abs(decoded[i])).toBe(limit);
    else expect(Math.abs(decoded[i] - original[i])).toBeLessThanOrEqual(step);
    expect(Number.isInteger(decoded[i] * pow2(precision))).toBe(true);
  }
  if (before.geometry.kind === "freehand" || before.geometry.kind === "polygon" || before.geometry.kind === "line" || before.geometry.kind === "rightTriangle") {
    for (let i = 0; i < original.length; i += 1) {
      if (Math.abs(original[i]) < limit) expect(Math.abs(decoded[i] - original[i])).toBeLessThanOrEqual(step / 2);
    }
  }
  expect(after.brush).toBe(before.brush);
  expect(after.color).toBe(canonicalColor(before.color));
  expect(after.fill).toBe(before.fill === undefined ? undefined : canonicalColor(before.fill));
  expect(after.width).toBe(before.width);
  expect(after.opacity).toBe(quantizeOpacity(before.opacity) / 200);
  expect(after.id).toBe(before.id);
}

