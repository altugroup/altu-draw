// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { emptyBoard, type TextBox } from "../types";
import { autocompletableBox, autocompleteBox, mathSource } from "./autocomplete";
import { autocompleteOptions, completableTex, formatDecimal } from "./cas";

const box = (text: string, id = "t1"): TextBox => ({
  color: "#ffffff",
  fontSize: 24,
  height: 80,
  id,
  text,
  width: 260,
  x: 10,
  y: 20,
});

const lines = (latex: string) => autocompleteOptions(latex)?.map((option) => `${option.kind}: ${option.line}`);

describe("which text can be completed", () => {
  it("is one formula and nothing else", () => {
    expect(mathSource("$$12\\cdot 7+3=$$")).toBe("12\\cdot 7+3=");
    expect(mathSource("  \\[ x^2 \\]\n")).toBe("x^2");
    expect(mathSource("$x+1$")).toBe("x+1");
    expect(mathSource("Answer: $$x$$")).toBeNull();
    expect(mathSource("$$a$$ $$b$$")).toBeNull();
    expect(mathSource("$$  $$")).toBeNull();
    expect(mathSource("12 + 3")).toBeNull();
  });

  it("is a selection of exactly one such box", () => {
    const board = { ...emptyBoard(), texts: [box("$$1+1$$"), box("hello", "t2")] };
    expect(autocompletableBox(board, ["t1"])?.id).toBe("t1");
    expect(autocompletableBox(board, ["t2"])).toBeNull();
    expect(autocompletableBox(board, ["t1", "t2"])).toBeNull();
    expect(autocompletableBox(board, [])).toBeNull();
  });
});

describe("the result box", () => {
  it("goes under the formula as shown, in its style", () => {
    const next = autocompleteBox(box("$$1+1$$"), 120, "=2", "r1");
    expect(next).toEqual({
      color: "#ffffff",
      fontSize: 24,
      height: 24 * 1.25 * 2 + 12,
      id: "r1",
      text: "$$=2$$",
      width: 260,
      x: 10,
      y: 140,
    });
    expect(autocompleteBox(box("$$1+1$$"), 40, "=2", "r1").y).toBe(100);
  });
});

describe("computer algebra", () => {
  it("drops what asks for the result", () => {
    expect(completableTex(" 12\\cdot7+3 = ")).toBe("12\\cdot7+3");
    expect(completableTex("= x^2+2x+1")).toBe("x^2+2x+1");
    expect(completableTex("\\approx 0.5")).toBe("0.5");
  });

  it("writes decimals with at most 10 significant digits", () => {
    expect(formatDecimal(1 / 3)).toBe("0.3333333333");
    expect(formatDecimal(87)).toBe("87");
    expect(formatDecimal(-2.5)).toBe("-2.5");
    expect(formatDecimal(2 ** 100)).toBe("1.2676506\\times10^{30}");
    expect(formatDecimal(1e-9)).toBe("1\\times10^{-9}");
    expect(formatDecimal(0)).toBe("0");
  });

  it("calculates (the issue's examples)", () => {
    expect(lines("12\\cdot 7+3=")).toEqual(["calculate: =87"]);
    expect(lines("\\int_0^1 x^2\\,dx=")).toEqual(["calculate: =\\frac{1}{3}", "decimal: \\approx 0.3333333333"]);
    expect(lines("(x+1)^2=")).toEqual(["expand: =x^2+2x+1"]);
    expect(lines("2x+3=7")).toEqual(["solve: x=2"]);
  });

  it("offers each kind of result", () => {
    expect(lines("x^2-5x+6=0")).toEqual(["solve: x=2,\\quad x=3"]);
    expect(lines("\\frac{1}{2}+\\frac{1}{3}")).toEqual(["calculate: =\\frac{5}{6}", "decimal: \\approx 0.8333333333"]);
    expect(lines("\\sqrt{2}")).toEqual(["decimal: \\approx 1.414213562"]);
    expect(lines("\\sin^2x+\\cos^2x")).toEqual(["simplify: =1"]);
    expect(lines("a^2-b^2")).toEqual(["factor: =(a+b)(a-b)"]);
    expect(lines("= x^2+2x+1")).toEqual(["factor: =(x+1)^2"]);
    expect(lines("\\frac{d}{dx}x^3")).toEqual(["calculate: =3x^2"]);
    expect(lines("\\int x\\cos x\\,dx")).toEqual(["calculate: =x\\sin(x)+\\cos(x)"]);
    expect(lines("0.1+0.2")).toEqual(["calculate: =0.3"]);
  });

  it("solves for each variable, leaving out what is already solved", () => {
    expect(lines("y=2x+1")).toEqual(["solve: x=\\frac{y}{2}-\\frac{1}{2}"]);
    expect(autocompleteOptions("y=2x+1")?.[0].variable).toBe("x");
  });

  it("offers nothing when there is nothing to do, and null when it isn't math", () => {
    expect(lines("x+y")).toEqual([]);
    expect(lines("3=3")).toEqual([]);
    expect(lines("\\frac{1}{0}")).toEqual([]);
    expect(autocompleteOptions("\\frac{")).toBeNull();
    expect(autocompleteOptions("=")).toBeNull();
  });
});
