// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, readFileSync } from "node:fs";
import * as ort from "onnxruntime-web";
import { describe, expect, it } from "vitest";
import { emptyBoard, type Stroke } from "../types";
import { convertibleStrokes, mathTextBox, replaceWithMath } from "./convert";
import { drawFormula, MODEL_SIDE, modelInput } from "./rasterize";
import { OnDeviceMathRecognizer } from "./recognizer";
import { MathTokenizer, tidyLatex } from "./tokenizer";

let next = 0;
const stroke = (points: [number, number][], color = "#000000"): Stroke => ({
  brush: "pen",
  color,
  geometry: { kind: "freehand", points: points.map(([x, y]) => ({ x, y })) },
  id: `s${next++}`,
  opacity: 1,
  width: 3,
});
const arc = (cx: number, cy: number, r: number, a0: number, a1: number): [number, number][] =>
  Array.from({ length: 24 }, (_, i) => {
    const a = a0 + ((a1 - a0) * i) / 23;
    return [cx + r * Math.cos(a), cy + r * Math.sin(a)];
  });

/** A handwritten-looking x². */
const xSquared = () => [
  stroke([[0, 20], [30, 60]]),
  stroke([[30, 20], [0, 60]]),
  stroke([...arc(45, 8, 7, Math.PI, 2 * Math.PI + 0.6), [38, 24], [54, 24]]),
];

describe("tidyLatex", () => {
  it("drops the model's spaces between tokens", () => {
    expect(tidyLatex(" x ^ { 2 } + \\frac { a } { b } ")).toBe("x^{2}+\\frac{a}{b}");
  });
  it("keeps a space between a control word and a letter", () => {
    expect(tidyLatex("\\alpha x + \\int _ { 0 } ^ { 1 } \\sin x d x")).toBe("\\alpha x+\\int_{0}^{1}\\sin xdx");
  });
});

describe("MathTokenizer", () => {
  const tokenizer = new MathTokenizer({
    added_tokens: [
      { content: "<s>", id: 1, special: true },
      { content: "</s>", id: 2, special: true },
    ],
    model: { vocab: { "<s>": 1, "</s>": 2, "x": 5, "Ġ^": 6, "Ġ{": 7, "Ġ2": 8, "Ġ}": 9, "\\": 10, "alpha": 11 } },
  });
  it("decodes byte-level tokens and skips special ones", () => {
    expect(tokenizer.decode([1, 5, 6, 7, 8, 9, 2])).toBe("x^{2}");
    expect(tokenizer.decode([10, 11])).toBe("\\alpha");
  });
});

describe("rasterize", () => {
  it("draws ink black on white at a fixed ink height", () => {
    const picture = drawFormula(xSquared())!;
    expect(picture.height).toBeGreaterThan(96);
    expect(Math.min(...picture.data)).toBe(0);
    expect(picture.data[0]).toBe(255);
  });
  it("makes a normalised 3 × 384 × 384 tensor", () => {
    const tensor = modelInput(xSquared())!;
    expect(tensor.length).toBe(3 * MODEL_SIDE * MODEL_SIDE);
    const plane = tensor.subarray(0, MODEL_SIDE * MODEL_SIDE);
    expect(plane.reduce((a, b) => Math.max(a, b), -Infinity)).toBeCloseTo(1);
    expect(plane.reduce((a, b) => Math.min(a, b), Infinity)).toBeLessThan(-0.5);
    expect(tensor[2 * plane.length + 1000]).toBe(plane[1000]);
  });
  it("has nothing to draw without strokes", () => {
    expect(modelInput([])).toBeNull();
  });
});

describe("convert", () => {
  const strokes = xSquared();
  const text = { color: "#000", fontSize: 18, height: 40, id: "t", text: "hi", width: 100, x: 0, y: 0 };
  const board = { ...emptyBoard(), strokes: [...strokes, stroke([[200, 200], [210, 210]])], texts: [text] };

  it("converts selections of strokes only", () => {
    expect(convertibleStrokes(board, [strokes[0].id, strokes[1].id])).toHaveLength(2);
    expect(convertibleStrokes(board, [strokes[0].id, "t"])).toBeNull();
    expect(convertibleStrokes(board, [])).toBeNull();
    expect(convertibleStrokes(board, ["gone"])).toBeNull();
  });

  it("replaces the strokes with a display-math box over the ink", () => {
    const box = mathTextBox(strokes, "x^{2}", 1)!;
    expect(box.text).toBe("$$x^{2}$$");
    expect(box.color).toBe("#000000");
    expect(box.x + box.width / 2).toBeCloseTo(27, 0);
    expect(box.fontSize).toBeCloseTo((60 - 1) * 0.6, 1);
    const after = replaceWithMath(board, strokes, box);
    expect(after.strokes).toHaveLength(1);
    expect(after.texts.map((t) => t.id)).toEqual(["t", box.id]);
  });

  it("sizes the box for the zoom", () => {
    const box = mathTextBox([stroke([[0, 0], [4, 4]])], "x", 2)!;
    expect(box.width).toBe(65);
    expect(box.fontSize).toBe(7);
  });
});

// The real model, when `node web/math-model.mjs` has fetched it.
const MODEL = "public/math/";
describe.skipIf(!existsSync(`${MODEL}encoder_model.onnx`))("on-device model", () => {
  it("reads handwritten x²", async () => {
    const recognizer = new OnDeviceMathRecognizer(MODEL, async () => ort, async (url) => new Uint8Array(readFileSync(url)));
    const latex = await recognizer.recognize(modelInput(xSquared())!);
    expect(latex).toMatch(/\^\{?2\}?$/);
  }, 60_000);
});
