// SPDX-License-Identifier: AGPL-3.0-or-later

import { ComputeEngine, isExpression, isNumber, type Expression } from "@cortex-js/compute-engine";
import type { AutocompleteOption } from "./autocomplete";

/**
 * The computer algebra behind "Autocomplete" (spec §9.7): the results a
 * formula can be completed with. Runs on the device with the Compute Engine
 * (MIT, https://cortexjs.io/compute-engine/); nothing is sent anywhere.
 *
 * This module is large (the engine is ~1.8 MB gzipped), so the web app
 * loads it only when Autocomplete is first used, and the iPad app runs the
 * same code in JavaScriptCore (`cas.jsc.ts`, bundled by `ios/cas-sync.mjs`)
 * so both apps offer the same results.
 */

type Expr = Expression;

/** How results are written: plain digits, `i` and `e`, at most 10 significant digits for floats. */
const LATEX = {
  digitGroupSeparator: "",
  digits: { significant: 10 },
  exponentialE: "e",
  imaginaryUnit: "i",
  prettify: true,
};
/** Each operation gets at most this long; one that runs out is left out. */
const TIME_LIMIT_MS = 3000;
/** More solutions than this are not listed. */
const MAX_SOLUTIONS = 6;
/** At most this many variables are offered to solve for. */
const MAX_VARIABLES = 3;
/** Results that are not an answer: undefined, or division by zero. */
const NOT_AN_ANSWER = ["NaN", "ComplexInfinity", "Undefined"];
const NOT_AN_ANSWER_LATEX = ["\\tilde\\infty", "\\operatorname{NaN}", "\\mathrm{NaN}"];

let shared: ComputeEngine | null = null;
const engine = () => (shared ??= new ComputeEngine());

const toLatex = (expr: Expr) => expr.toLatex(LATEX);

function timed<T>(ce: ComputeEngine, run: () => T): T | null {
  try {
    return ce.withTimeLimit(TIME_LIMIT_MS, run as () => T extends Promise<unknown> ? never : T);
  } catch {
    return null;
  }
}

/** Whether a result is something worth writing down. */
function isAnswer(expr: Expr | null): expr is Expr {
  if (!expr || !expr.isValid) return false;
  if (NOT_AN_ANSWER.some((name) => expr.has(name))) return false;
  const latex = toLatex(expr);
  return !NOT_AN_ANSWER_LATEX.some((bad) => latex.includes(bad));
}

/**
 * The formula's LaTeX without what asks for the result: a trailing `=`,
 * or a leading `=` or `\approx` (a previous result can be completed again).
 */
export function completableTex(source: string): string {
  return source
    .trim()
    .replace(/^(=|\\approx)\s*/, "")
    .replace(/\s*=$/, "")
    .trim();
}

/** A real number with at most 10 significant digits: plain, or `m \times 10^{e}` when very large or small. */
export function formatDecimal(value: number): string {
  if (value === 0) return "0";
  const size = Math.abs(value);
  if (size >= 1e-6 && size < 1e10) {
    const fixed = value.toPrecision(10);
    return fixed.includes(".") ? fixed.replace(/0+$/, "").replace(/\.$/, "") : fixed;
  }
  const [mantissa, exponent] = value.toExponential(9).split("e");
  const digits = mantissa.includes(".") ? mantissa.replace(/0+$/, "").replace(/\.$/, "") : mantissa;
  return `${digits}\\times10^{${Number(exponent)}}`;
}

/** Variables to solve for: x, y, z, t first, then the others in order. */
function variableOrder(names: readonly string[]): string[] {
  const preferred = ["x", "y", "z", "t"];
  const rank = (name: string) => {
    const index = preferred.indexOf(name);
    return index < 0 ? preferred.length : index;
  };
  return [...names].sort((a, b) => rank(a) - rank(b) || a.localeCompare(b)).slice(0, MAX_VARIABLES);
}

/** Real roots from smallest to largest; otherwise as found. */
function sortRoots(roots: Expr[]): Expr[] {
  const values = roots.map((root) => (root.im === 0 && typeof root.re === "number" ? root.re : Number.NaN));
  if (values.some((value) => !Number.isFinite(value))) return roots;
  return roots.map((root, index) => ({ root, value: values[index] })).sort((a, b) => a.value - b.value).map(({ root }) => root);
}

function solveOptions(ce: ComputeEngine, equation: Expr, raw: Expr): AutocompleteOption[] {
  const options: AutocompleteOption[] = [];
  const shown = toLatex(raw);
  for (const name of variableOrder(equation.unknowns)) {
    const found = timed(ce, () => equation.solve(name));
    // A list of roots (a system's assignments are not offered).
    if (!Array.isArray(found) || found.length === 0 || found.length > MAX_SOLUTIONS) continue;
    const roots = found as unknown[];
    const solutions = roots.filter((root): root is Expr => isExpression(root) && isAnswer(root));
    if (solutions.length !== roots.length) continue;
    const variable = toLatex(ce.box(name));
    const line = sortRoots(solutions)
      .map((root) => `${variable}=${toLatex(root)}`)
      .join(",\\quad ");
    // Already solved for this variable (`y=2x+1`, solving for y).
    if (line === shown) continue;
    options.push({ kind: "solve", line, variable });
  }
  return options;
}

function expressionOptions(ce: ComputeEngine, expr: Expr, raw: Expr): AutocompleteOption[] {
  const symbolic = expr.unknowns.length > 0;
  // A result the formula already shows is no result. With variables the
  // canonical form counts too (it only reorders); without, it is already
  // the arithmetic done, which is the answer.
  const shown = new Set([toLatex(raw)]);
  if (symbolic) shown.add(toLatex(expr));

  const options: AutocompleteOption[] = [];
  const lines = new Set<string>();
  const offer = (kind: AutocompleteOption["kind"], line: string, latex: string) => {
    if (shown.has(latex) || lines.has(line)) return;
    lines.add(line);
    options.push({ kind, line });
  };

  const operations: [AutocompleteOption["kind"], () => Expr][] = [
    ["calculate", () => expr.evaluate()],
    ...(symbolic
      ? ([
          ["simplify", () => expr.simplify()],
          ["expand", () => ce.box(["Expand", expr.json]).evaluate()],
          ["factor", () => ce.box(["Factor", expr.json]).evaluate()],
        ] as [AutocompleteOption["kind"], () => Expr][])
      : []),
  ];
  for (const [kind, run] of operations) {
    const result = timed(ce, run);
    if (!isAnswer(result)) continue;
    const latex = toLatex(result);
    offer(kind, `=${latex}`, latex);
  }

  if (!symbolic) {
    const numeric = timed(ce, () => expr.N());
    const re = numeric?.re;
    if (numeric && isAnswer(numeric) && numeric.im === 0 && typeof re === "number" && Number.isFinite(re)) {
      const decimal = formatDecimal(re);
      // "=" only when nothing was rounded away: an exact number whose 10 digits are the whole value.
      const exact = isNumber(numeric) && numeric.operator !== "Measurement" && Number(re.toPrecision(10)) === re;
      offer("decimal", `${exact ? "=" : "\\approx "}${decimal}`, decimal);
    }
  }
  return options;
}

/**
 * The results a formula can be completed with, in the order offered:
 * calculate, simplify, expand, factor, decimal; for an equation, solve for
 * each variable. Results equal to the formula or to an earlier result are
 * left out. Null when the LaTeX can't be read as math.
 */
export function autocompleteOptions(source: string): AutocompleteOption[] | null {
  const tex = completableTex(source);
  if (tex === "") return null;
  const ce = engine();
  const expr = timed(ce, () => ce.parse(tex));
  if (!expr || !expr.isValid) return null;
  const raw = timed(ce, () => ce.parse(tex, { form: "raw" })) ?? expr;
  if (expr.operator === "Equal") return expr.unknowns.length > 0 ? solveOptions(ce, expr, raw) : [];
  return expressionOptions(ce, expr, raw);
}
