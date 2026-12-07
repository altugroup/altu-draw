// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** Quick and custom colours (spec §9.3): the list rules behind the drag and drop. */

const SIX = ["#ffffff", "#171C38", "#e4572e", "#2563eb", "#2e7d32", "#f5c542"];
const EIGHT = [...SIX, "#7b2cbf", "#64748b"];
const ONE = ["#e4572e"];
const many = (n: number) => Array.from({ length: n }, (_, i) => `#0000${i.toString(16).padStart(2, "0")}`);
const CENTRES = [10, 34, 58, 82, 106, 130];
const CENTRES8 = [10, 34, 58, 82, 106, 130, 154, 178];

export const COLOUR_GROUPS: Group[] = [
  { fn: "quickColours.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "quickColours.parseHexColour",
    cases: [
      ["#ff8a4c", "six digits"],
      ["FF8A4C", "no #, upper case"],
      ["  #AbC ", "three digits with spaces"],
      ["abc", "three digits, no #"],
      ["#abcd", "four digits"],
      ["#ff8a4", "five digits"],
      ["#gg0000", "not hex"],
      ["", "empty"],
      ["##ffffff", "two #"],
    ].map(([text, name]) => ({ name, input: { text } })),
  },
  {
    fn: "quickColours.isHexColour",
    cases: [
      ["#171C38", "mixed case"],
      ["#ffffff", "lower case"],
      ["ffffff", "no #"],
      ["#fff", "three digits"],
      [12, "a number"],
      [null, "null"],
    ].map(([value, name]) => ({ name: name as string, input: { value } })),
  },
  {
    fn: "quickColours.quickColoursFull",
    cases: [
      { name: "six: room", input: { colour: "#7b2cbf", quick: SIX } },
      { name: "eight, new colour: full", input: { colour: "#d946ef", quick: EIGHT } },
      { name: "eight, colour already there (other case): a move, not full", input: { colour: "#171c38", quick: EIGHT } },
      { name: "nine (more than the cap): full", input: { colour: "#d946ef", quick: [...EIGHT, "#000000"] } },
    ],
  },
  {
    fn: "quickColours.quickDropTarget",
    cases: [
      { name: "left of everything", input: { centres: CENTRES, full: false, x: 0 } },
      { name: "between the first two", input: { centres: CENTRES, full: false, x: 20 } },
      { name: "on a centre goes after it", input: { centres: CENTRES, full: false, x: 58 } },
      { name: "right of everything", input: { centres: CENTRES, full: false, x: 400 } },
      { name: "empty group", input: { centres: [], full: false, x: 50 } },
      { name: "full: nearest swatch", input: { centres: CENTRES8, full: true, x: 60 } },
      { name: "full: tie goes left", input: { centres: CENTRES8, full: true, x: 46 } },
      { name: "full: far right is the last swatch", input: { centres: CENTRES8, full: true, x: 900 } },
      { name: "full: far left is the first swatch", input: { centres: CENTRES8, full: true, x: -40 } },
    ],
  },
  {
    fn: "quickColours.dropQuickColour",
    cases: [
      { name: "insert a new colour in the middle", input: { colour: "#7b2cbf", quick: SIX, target: { index: 2, kind: "insert" } } },
      { name: "insert at the start", input: { colour: "#7b2cbf", quick: SIX, target: { index: 0, kind: "insert" } } },
      { name: "insert at the end", input: { colour: "#7b2cbf", quick: SIX, target: { index: 6, kind: "insert" } } },
      { name: "index past the end is the end", input: { colour: "#7b2cbf", quick: SIX, target: { index: 99, kind: "insert" } } },
      { name: "insert into a full list is refused", input: { colour: "#d946ef", quick: EIGHT, target: { index: 3, kind: "insert" } } },
      { name: "replace at the cap", input: { colour: "#d946ef", quick: EIGHT, target: { index: 3, kind: "replace" } } },
      { name: "a colour already there moves (insert, rightwards)", input: { colour: "#e4572e", quick: SIX, target: { index: 5, kind: "insert" } } },
      { name: "a colour already there moves (insert, leftwards, other case)", input: { colour: "#F5C542", quick: SIX, target: { index: 1, kind: "insert" } } },
      { name: "dropped in the gap either side of itself: unchanged", input: { colour: "#e4572e", quick: SIX, target: { index: 3, kind: "insert" } } },
      { name: "a colour already there, replace target: moves there", input: { colour: "#ffffff", quick: EIGHT, target: { index: 4, kind: "replace" } } },
      { name: "replace onto itself: unchanged", input: { colour: "#2563eb", quick: EIGHT, target: { index: 3, kind: "replace" } } },
      { name: "not a colour: refused", input: { colour: "red", quick: SIX, target: { index: 0, kind: "insert" } } },
      { name: "into an empty list", input: { colour: "#7b2cbf", quick: [], target: { index: 0, kind: "replace" } } },
    ],
  },
  {
    fn: "quickColours.moveQuickColour",
    cases: [
      { name: "first to the end", input: { from: 0, quick: SIX, to: 6 } },
      { name: "last to the start", input: { from: 5, quick: SIX, to: 0 } },
      { name: "into the gap before itself: unchanged", input: { from: 2, quick: SIX, to: 2 } },
      { name: "into the gap after itself: unchanged", input: { from: 2, quick: SIX, to: 3 } },
      { name: "one to the right", input: { from: 2, quick: SIX, to: 4 } },
      { name: "from out of range: unchanged", input: { from: 9, quick: SIX, to: 0 } },
      { name: "to past the end clamps", input: { from: 1, quick: SIX, to: 40 } },
    ],
  },
  {
    fn: "quickColours.removeQuickColour",
    cases: [
      { name: "remove the third", input: { index: 2, quick: SIX } },
      { name: "remove the last of two", input: { index: 1, quick: ["#ffffff", "#e4572e"] } },
      { name: "the only one stays", input: { index: 0, quick: ONE } },
      { name: "out of range: unchanged", input: { index: 6, quick: SIX } },
    ],
  },
  {
    fn: "quickColours.addCustomColour",
    cases: [
      { name: "to an empty row", input: { colour: "#123456", custom: [] } },
      { name: "at the end", input: { colour: "#123456", custom: ["#abcdef"] } },
      { name: "already there (other case): unchanged", input: { colour: "#ABCDEF", custom: ["#abcdef"] } },
      { name: "a full row (16): refused", input: { colour: "#123456", custom: many(16) } },
      { name: "fifteen: the sixteenth fits", input: { colour: "#123456", custom: many(15) } },
      { name: "not a colour: refused", input: { colour: "#12345", custom: [] } },
    ],
  },
  {
    fn: "quickColours.editCustomColour",
    cases: [
      { name: "change the second", input: { colour: "#ff0000", custom: ["#111111", "#222222", "#333333"], index: 1 } },
      { name: "to a colour the row has: the edited one goes", input: { colour: "#333333", custom: ["#111111", "#222222", "#333333"], index: 1 } },
      { name: "to itself in another case", input: { colour: "#AAAAAA", custom: ["#aaaaaa"], index: 0 } },
      { name: "to itself: unchanged", input: { colour: "#aaaaaa", custom: ["#aaaaaa"], index: 0 } },
      { name: "out of range: unchanged", input: { colour: "#ff0000", custom: ["#111111"], index: 3 } },
      { name: "not a colour: unchanged", input: { colour: "nope", custom: ["#111111"], index: 0 } },
    ],
  },
  {
    fn: "quickColours.removeCustomColour",
    cases: [
      { name: "remove the first", input: { custom: ["#111111", "#222222"], index: 0 } },
      { name: "remove the only one", input: { custom: ["#111111"], index: 0 } },
      { name: "out of range: unchanged", input: { custom: ["#111111"], index: -1 } },
    ],
  },
  {
    fn: "quickColours.normalizeColourPrefs",
    cases: [
      { name: "valid as it is", input: { value: { custom: ["#123456"], quick: ["#ffffff", "#171C38"] } } },
      { name: "nothing gives the defaults", input: { value: null } },
      { name: "empty quick list gives the default six", input: { value: { custom: [], quick: [] } } },
      { name: "drops bad entries and doubles", input: { value: { custom: ["#123456", "#123456", 5, "blue", "#ABCDEF"], quick: ["#e4572e", "#E4572E", "#fff", "#2563eb"] } } },
      { name: "cuts to the caps", input: { value: { custom: many(20), quick: [...EIGHT, "#000000", "#111111"] } } },
      { name: "not arrays", input: { value: { custom: "#123456", quick: { a: 1 } } } },
    ],
  },
];
