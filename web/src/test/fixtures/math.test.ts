// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { drawFormula, modelInput } from "../../app/_lib/board/math/rasterize";
import { tidyLatex } from "../../app/_lib/board/math/tokenizer";
import type { Stroke, StrokeGeometry } from "../../app/_lib/board/types";
import { fixturePath, readFixtureJson } from "../fixtures";

/**
 * fixtures/math/raster.json: the picture the math model reads, for a few
 * pieces of handwriting (spec §9.7). The iPad's MathTests read the same
 * file, so both apps hand the model the same pixels. `pnpm fixtures`
 * rewrites it.
 */

type Case = {
  name: string;
  strokes: { color: string; geometry: StrokeGeometry; width: number }[];
  width: number;
  height: number;
  /** Sum of the picture's bytes, and some of them: [index, value]. */
  inkSum: number;
  ink: [number, number][];
  /** Sum of the tensor (as float64 of the float32 values), and some values. */
  tensorSum: number;
  tensor: [number, number][];
};

const arc = (cx: number, cy: number, r: number, a0: number, a1: number, n = 24) =>
  Array.from({ length: n }, (_, i) => {
    const a = a0 + ((a1 - a0) * i) / (n - 1);
    return { x: cx + r * Math.cos(a), y: cy + r * Math.sin(a) };
  });
const free = (points: { x: number; y: number }[]): StrokeGeometry => ({ kind: "freehand", points });
const xy = (...pairs: [number, number][]) => pairs.map(([x, y]) => ({ x, y }));

const INPUT: Pick<Case, "name" | "strokes">[] = [
  {
    name: "x squared",
    strokes: [
      { color: "#000000", geometry: free(xy([0, 20], [30, 60])), width: 3 },
      { color: "#000000", geometry: free(xy([30, 20], [0, 60])), width: 3 },
      { color: "#000000", geometry: free([...arc(45, 8, 7, Math.PI, 2 * Math.PI + 0.6), ...xy([38, 24], [54, 24])]), width: 3 },
    ],
  },
  {
    name: "wide, thin pen, zoomed out",
    strokes: [
      { color: "#e05252", geometry: free(xy([0, 0], [400, 3], [800, 0], [1200, 5], [1600, 2])), width: 0.4 },
      { color: "#e05252", geometry: { from: { x: 0, y: 40 }, kind: "line", to: { x: 1600, y: 41.5 } }, width: 0.4 },
    ],
  },
  {
    name: "shapes and a dot",
    strokes: [
      { color: "#2563eb", geometry: { cx: 20, cy: 20, kind: "circle", r: 15 }, width: 2 },
      { color: "#2563eb", geometry: { kind: "square", side: 25, x: 50, y: 8 }, width: 2 },
      { color: "#2563eb", geometry: { h: 30, kind: "triangle", w: 30, x: 90, y: 5 }, width: 2 },
      { color: "#2563eb", geometry: { kind: "rightTriangle", x0: 130, x1: 160, y0: 5, y1: 35 }, width: 2 },
      { color: "#2563eb", geometry: free(xy([175, 30])), width: 8 },
    ],
  },
];

const PICKS = [0, 1, 777, 5000, 12345, 40000];
const TENSOR_PICKS = [0, 383, 384 * 192 + 192, 384 * 384 - 1, 384 * 384 + 1000, 2 * 384 * 384 + 77777];

function compute(input: Pick<Case, "name" | "strokes">): Case {
  const strokes: Stroke[] = input.strokes.map((s, i) => ({ brush: "pen", id: `m${i}`, opacity: 1, ...s }));
  const picture = drawFormula(strokes)!;
  const tensor = modelInput(strokes)!;
  let inkSum = 0;
  for (const value of picture.data) inkSum += value;
  let tensorSum = 0;
  for (const value of tensor) tensorSum += value;
  return {
    ...input,
    height: picture.height,
    ink: PICKS.filter((i) => i < picture.data.length).map((i) => [i, picture.data[i]]),
    inkSum,
    tensor: TENSOR_PICKS.map((i) => [i, tensor[i]]),
    tensorSum,
    width: picture.width,
  };
}

const FILE = fixturePath("math", "raster.json");

describe("fixtures/math/raster.json", () => {
  const cases = INPUT.map(compute);
  if (process.env.UPDATE_FIXTURES) {
    mkdirSync(fixturePath("math"), { recursive: true });
    const tidy = ["x ^ { 2 } + 1", "\\alpha x + \\int _ { 0 } ^ { 1 } \\sin x d x", "\\frac { a } { b }", "  "].map((source) => [source, tidyLatex(source)]);
    writeFileSync(FILE, `${JSON.stringify({ cases, tidy }, null, 1)}\n`);
  }
  it("matches the stored pictures", () => {
    expect(existsSync(FILE)).toBe(true);
    const stored = readFixtureJson<{ cases: Case[]; tidy: [string, string][] }>("math", "raster.json");
    expect(cases).toEqual(stored.cases);
    for (const [source, tidied] of stored.tidy) expect(tidyLatex(source)).toBe(tidied);
  });
});
