// SPDX-License-Identifier: AGPL-3.0-or-later

import { QUICK_COLOURS } from "./tools";

/**
 * The account's own colours (spec §9.3): the toolbar's quick colours, which
 * the user arranges by dragging, and "My colours" in the palette.
 *
 * Pure list rules, shared with the iPad through the logic vectors
 * (`quickColours.*`). Every function returns a new list, or the same list
 * unchanged when the change is refused (a cap, the last quick colour, a
 * colour that is not "#rrggbb").
 *
 * Colours are compared without regard to case ("#333B61" = "#333b61"), so
 * a list never holds the same colour twice. Colours the user types are
 * stored in lower case; the built-in ones keep their spelling.
 */

/** At most this many quick colours on the toolbar. */
export const QUICK_COLOURS_MAX = 8;
/** At least this many: the last one cannot be removed. */
export const QUICK_COLOURS_MIN = 1;
/** At most this many colours under "My colours". */
export const CUSTOM_COLOURS_MAX = 16;

export type ColourPrefs = {
  /** "My colours" in the palette, in the order they were added. */
  custom: string[];
  /** The toolbar's quick colours, left to right. */
  quick: string[];
};

/** The quick colours an account starts with, and gets back on reset. */
export const DEFAULT_COLOUR_PREFS: ColourPrefs = { custom: [], quick: [...QUICK_COLOURS] };

const HEX6 = /^#[0-9a-fA-F]{6}$/;

/** Whether `value` is a colour as stored: "#" and six hex digits. */
export const isHexColour = (value: unknown): value is string => typeof value === "string" && HEX6.test(value);

/**
 * A colour the user typed, as stored ("#rrggbb", lower case), or null.
 * Takes "#rgb", "rgb", "#rrggbb" or "rrggbb", with spaces around.
 */
export function parseHexColour(text: string): string | null {
  const raw = text.trim().replace(/^#/, "");
  if (/^[0-9a-fA-F]{3}$/.test(raw)) {
    return `#${[...raw].map((digit) => digit + digit).join("")}`.toLowerCase();
  }
  if (/^[0-9a-fA-F]{6}$/.test(raw)) return `#${raw}`.toLowerCase();
  return null;
}

export const sameColour = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

/** Where `colour` is in `list`, or −1. */
export const colourIndex = (list: string[], colour: string) => list.findIndex((item) => sameColour(item, colour));

/** Whether dropping `colour` on the quick colours would need a free place that is not there. */
export const quickColoursFull = (quick: string[], colour: string) =>
  quick.length >= QUICK_COLOURS_MAX && colourIndex(quick, colour) < 0;

/** Where a colour dropped on the quick-colour group lands. */
export type QuickDropTarget = { index: number; kind: "insert" | "replace" };

/**
 * The drop target for a pointer at `x` over the quick-colour group, from
 * the swatch centres (screen x, left to right) as they were when the drag
 * began. Not full: insert before the first swatch whose centre is right of
 * `x` (or at the end). Full (`quickColoursFull`): replace the swatch whose
 * centre is nearest (the left one on a tie).
 */
export function quickDropTarget(centres: number[], x: number, full: boolean): QuickDropTarget {
  if (full && centres.length > 0) {
    let nearest = 0;
    centres.forEach((centre, index) => {
      if (Math.abs(centre - x) < Math.abs(centres[nearest] - x)) nearest = index;
    });
    return { index: nearest, kind: "replace" };
  }
  return { index: centres.filter((centre) => centre <= x).length, kind: "insert" };
}

/**
 * The quick colours after `colour` is dropped on `target` — from the
 * palette, or a quick colour itself (a reorder).
 *
 * - insert, colour already there: it moves to the gap (`index` counts the
 *   gaps of the list as it is, so the gaps either side of it leave it put);
 * - insert, new colour: placed in the gap, refused when there are
 *   `QUICK_COLOURS_MAX` already;
 * - replace: the swatch at `index` becomes the colour (a colour already
 *   elsewhere in the list moves there instead).
 */
export function dropQuickColour(quick: string[], colour: string, target: QuickDropTarget): string[] {
  if (!isHexColour(colour)) return quick;
  const index = Math.max(0, Math.min(target.index, target.kind === "replace" ? quick.length - 1 : quick.length));
  const existing = colourIndex(quick, colour);
  if (target.kind === "replace" && quick.length > 0) {
    if (existing === index) return quick;
    if (existing >= 0) return moveQuickColour(quick, existing, index > existing ? index + 1 : index);
    return quick.map((item, at) => (at === index ? colour : item));
  }
  if (existing >= 0) return moveQuickColour(quick, existing, index);
  if (quick.length >= QUICK_COLOURS_MAX) return quick;
  return [...quick.slice(0, index), colour, ...quick.slice(index)];
}

/**
 * Move the quick colour at `from` into the gap `to` (0 = before the first,
 * length = after the last).
 */
export function moveQuickColour(quick: string[], from: number, to: number): string[] {
  if (from < 0 || from >= quick.length) return quick;
  const gap = Math.max(0, Math.min(to, quick.length));
  const at = gap > from ? gap - 1 : gap;
  if (at === from) return quick;
  const rest = quick.filter((_, index) => index !== from);
  return [...rest.slice(0, at), quick[from], ...rest.slice(at)];
}

/** Remove the quick colour at `index`; the last one stays. */
export function removeQuickColour(quick: string[], index: number): string[] {
  if (index < 0 || index >= quick.length || quick.length <= QUICK_COLOURS_MIN) return quick;
  return quick.filter((_, at) => at !== index);
}

/** Add a colour under "My colours": at the end; refused when it is there already or the row is full. */
export function addCustomColour(custom: string[], colour: string): string[] {
  if (!isHexColour(colour) || colourIndex(custom, colour) >= 0 || custom.length >= CUSTOM_COLOURS_MAX) return custom;
  return [...custom, colour];
}

/**
 * Change the custom colour at `index`. When the new colour is another one
 * of the row already, the edited one goes (the row keeps no doubles).
 */
export function editCustomColour(custom: string[], index: number, colour: string): string[] {
  if (index < 0 || index >= custom.length || !isHexColour(colour)) return custom;
  const existing = colourIndex(custom, colour);
  if (existing === index) return custom[index] === colour ? custom : custom.map((item, at) => (at === index ? colour : item));
  if (existing >= 0) return removeCustomColour(custom, index);
  return custom.map((item, at) => (at === index ? colour : item));
}

export function removeCustomColour(custom: string[], index: number): string[] {
  if (index < 0 || index >= custom.length) return custom;
  return custom.filter((_, at) => at !== index);
}

function cleanList(value: unknown, max: number): string[] {
  if (!Array.isArray(value)) return [];
  const out: string[] = [];
  for (const item of value) {
    if (out.length >= max) break;
    if (isHexColour(item) && colourIndex(out, item) < 0) out.push(item);
  }
  return out;
}

/**
 * Colour preferences from storage or the server, made safe: only
 * "#rrggbb" colours, no doubles, at most the caps; no quick colours at all
 * gives the defaults.
 */
export function normalizeColourPrefs(value: unknown): ColourPrefs {
  const raw = typeof value === "object" && value !== null ? (value as Record<string, unknown>) : {};
  const quick = cleanList(raw.quick, QUICK_COLOURS_MAX);
  return {
    custom: cleanList(raw.custom, CUSTOM_COLOURS_MAX),
    quick: quick.length >= QUICK_COLOURS_MIN ? quick : [...DEFAULT_COLOUR_PREFS.quick],
  };
}
