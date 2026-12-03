// SPDX-License-Identifier: AGPL-3.0-or-later

import { Reader, Writer } from "./bytes";
import { fail } from "./errors";

/**
 * Colours (spec/board-format.md §5): one byte for a palette colour, or the
 * escape byte and four bytes of RGBA.
 *
 * The table is frozen for format version 1. It is the ink palette of
 * spec/tokens.json at the time the format was defined, in that order and
 * spelling; a colour added to the app's palette later is written as RGBA.
 */
export const FORMAT_PALETTE: readonly string[] = [
  "#ffffff",
  "#333B61",
  "#FFDE59",
  "#F7B5A6",
  "#00a6a6",
  "#66bfbf",
  "#e4572e",
  "#ff8a4c",
  "#f5c542",
  "#2e7d32",
  "#7ac943",
  "#7b2cbf",
  "#d946ef",
  "#2563eb",
  "#64748b",
];

export const COLOUR_ESCAPE = 0xff;

type Rgba = [number, number, number, number];

/** `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa` (any case) → RGBA, else null. */
export function parseColor(color: string): Rgba | null {
  if (typeof color !== "string" || !/^#(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(color)) return null;
  const hex = color.slice(1);
  const wide = hex.length <= 4 ? hex.replace(/./g, "$&$&") : hex;
  const channel = (i: number) => parseInt(wide.slice(2 * i, 2 * i + 2), 16);
  return [channel(0), channel(1), channel(2), wide.length === 8 ? channel(3) : 255];
}

const two = (value: number) => value.toString(16).padStart(2, "0");

const PALETTE_INDEX = new Map<number, number>(
  FORMAT_PALETTE.map((color, index) => {
    const [r, g, b] = parseColor(color)!;
    return [r * 65536 + g * 256 + b, index];
  })
);

const paletteIndex = ([r, g, b, a]: Rgba) => (a === 255 ? PALETTE_INDEX.get(r * 65536 + g * 256 + b) : undefined);

const formatRgba = ([r, g, b, a]: Rgba) => `#${two(r)}${two(g)}${two(b)}${a === 255 ? "" : two(a)}`;

/**
 * The spelling a colour has after a round trip: the palette's own spelling
 * for a palette colour, otherwise lower-case `#rrggbb` (or `#rrggbbaa` when
 * not opaque). Throws for anything that is not a hex colour.
 */
export function canonicalColor(color: string): string {
  const rgba = parseColor(color) ?? fail("model", `not a hex colour: ${String(color)}`);
  const index = paletteIndex(rgba);
  return index === undefined ? formatRgba(rgba) : FORMAT_PALETTE[index];
}

export function writeColor(writer: Writer, color: string) {
  const rgba = parseColor(color) ?? fail("model", `not a hex colour: ${String(color)}`);
  const index = paletteIndex(rgba);
  if (index !== undefined) {
    writer.u8(index);
    return;
  }
  writer.u8(COLOUR_ESCAPE);
  for (const channel of rgba) writer.u8(channel);
}

export function readColor(reader: Reader): string {
  const first = reader.u8();
  if (first < FORMAT_PALETTE.length) return FORMAT_PALETTE[first];
  if (first !== COLOUR_ESCAPE) fail("value", `unknown palette index ${first}`);
  const rgba: Rgba = [reader.u8(), reader.u8(), reader.u8(), reader.u8()];
  if (paletteIndex(rgba) !== undefined) fail("canonical", "a palette colour written as RGBA");
  return formatRgba(rgba);
}
