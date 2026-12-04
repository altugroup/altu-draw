// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { autocompleteBox, mathSource, type AutocompleteOption } from "../../app/_lib/board/math/autocomplete";
import { autocompleteOptions } from "../../app/_lib/board/math/cas";
import type { TextBox } from "../../app/_lib/board/types";
import { fixturePath, readFixtureJson } from "../fixtures";

/**
 * fixtures/math/autocomplete.json: what "Autocomplete" offers for a set of
 * formulas, which texts count as one formula, and where a result box goes
 * (spec §9.7). The iPad's AutocompleteTests run its bundled copy of the
 * same computer algebra over the same file, so both apps offer the same
 * results. `pnpm fixtures` rewrites it.
 */

const FORMULAS = [
  "12\\cdot 7+3=",
  "\\int_0^1 x^2\\,dx=",
  "(x+1)^2=",
  "2x+3=7",
  "x^2-5x+6=0",
  "x^2+1=0",
  "y=2x+1",
  "\\frac{1}{2}+\\frac{1}{3}",
  "\\sqrt{2}",
  "\\pi",
  "\\sin^2x+\\cos^2x",
  "\\frac{x^2-1}{x+1}",
  "a^2-b^2",
  "= x^2+2x+1",
  "\\frac{d}{dx}x^3\\sin x",
  "\\int x\\cos x\\,dx",
  "\\int_0^1 e^{-x^2}dx",
  "\\sum_{k=1}^{10}k^2",
  "\\lim_{x\\to 0}\\frac{\\sin x}{x}",
  "2^{100}",
  "0.1+0.2",
  "\\sqrt{-4}",
  "5!",
  "x+y",
  "3=3",
  "\\frac{1}{0}",
  "\\frac{",
];

const TEXTS = ["$$12\\cdot 7+3=$$", "  \\[ x^2 \\]\n", "$x+1$", "Answer: $$x$$", "$$a$$ $$b$$", "$$  $$", "12 + 3", "\\$$1$$"];

const SOURCE: TextBox = { color: "#e4572e", fontSize: 24, height: 80, id: "f1", text: "$$1+1$$", width: 260, x: 10.5, y: -20 };
const BOXES: { shownHeight: number; line: string }[] = [
  { line: "=2", shownHeight: 120 },
  { line: "x=2,\\quad x=3", shownHeight: 40 },
];

type Stored = {
  boxes: { line: string; result: TextBox; shownHeight: number; source: TextBox }[];
  options: { latex: string; options: AutocompleteOption[] | null }[];
  sources: { source: string | null; text: string }[];
};

const FILE = fixturePath("math", "autocomplete.json");

describe("fixtures/math/autocomplete.json", () => {
  const computed: Stored = {
    boxes: BOXES.map(({ line, shownHeight }) => ({
      line,
      result: autocompleteBox(SOURCE, shownHeight, line, "r1"),
      shownHeight,
      source: SOURCE,
    })),
    options: FORMULAS.map((latex) => ({ latex, options: autocompleteOptions(latex) })),
    sources: TEXTS.map((text) => ({ source: mathSource(text), text })),
  };
  if (process.env.UPDATE_FIXTURES) {
    mkdirSync(fixturePath("math"), { recursive: true });
    writeFileSync(FILE, `${JSON.stringify(computed, null, 1)}\n`);
  }
  it("matches the stored results", () => {
    expect(existsSync(FILE)).toBe(true);
    expect(computed).toEqual(readFixtureJson<Stored>("math", "autocomplete.json"));
  });
});
