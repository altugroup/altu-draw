// SPDX-License-Identifier: AGPL-3.0-or-later

import { createItemId } from "../../createId";
import { splitLatex, TEXT_LINE_HEIGHT, TEXT_PADDING } from "../text";
import type { Board, TextBox } from "../types";

/**
 * "Autocomplete" on a formula (spec §9.7): which selections can be
 * completed, and the text box the chosen result goes in. Pure; the
 * computer algebra runs elsewhere (`cas.ts`).
 */

/** What a result does to the formula. */
export type AutocompleteKind = "calculate" | "decimal" | "simplify" | "expand" | "factor" | "solve";

export type AutocompleteOption = {
  kind: AutocompleteKind;
  /** The LaTeX of the result line, e.g. `= 87`, `\approx 0.3333333333` or `x = 2`. */
  line: string;
  /** For `solve`: the variable solved for, as LaTeX. */
  variable?: string;
};

/**
 * The LaTeX of a text whose only content is one formula (any delimiters,
 * spec §9.6), trimmed; null for anything else (plain text around it, two
 * formulas, an empty formula).
 */
export function mathSource(text: string): string | null {
  const parts = splitLatex(text);
  const math = parts.filter((part) => part.type === "math");
  if (math.length !== 1) return null;
  if (parts.some((part) => part.type === "text" && part.text.trim() !== "")) return null;
  const tex = math[0].type === "math" ? math[0].tex.trim() : "";
  return tex === "" ? null : tex;
}

/** The selected text box when the selection is exactly one box holding one formula; else null. */
export function autocompletableBox(board: Board, ids: readonly string[]): TextBox | null {
  if (ids.length !== 1) return null;
  const box = board.texts.find((item) => item.id === ids[0]);
  return box && mathSource(box.text) !== null ? box : null;
}

/**
 * The box that holds a result: directly under the formula's box as shown
 * (`shownHeight` ≥ its stored height when the formula is taller), with the
 * same left edge, width, font size and colour, tall enough for one line of
 * display math (it grows to fit, like any box).
 */
export function autocompleteBox(source: TextBox, shownHeight: number, line: string, id = createItemId()): TextBox {
  return {
    color: source.color,
    fontSize: source.fontSize,
    height: source.fontSize * TEXT_LINE_HEIGHT * 2 + 2 * TEXT_PADDING.y,
    id,
    text: `$$${line}$$`,
    width: source.width,
    x: source.x,
    y: source.y + Math.max(source.height, shownHeight),
  };
}
