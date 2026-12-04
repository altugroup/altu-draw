// SPDX-License-Identifier: AGPL-3.0-or-later

import * as quickColours from "../../../app/_lib/board/quickColours";
import { area, type FnSpec, type In } from "../harness";

/** The account's quick and custom colours (spec §9.3): list rules. */
export const COLOUR_FNS: FnSpec[] = [
  ...area("tools", "_lib/board/quickColours.ts", {
    "quickColours.constants": {
      input: {},
      kind: "constant",
      output: "{ CUSTOM_COLOURS_MAX, DEFAULT_COLOUR_PREFS, QUICK_COLOURS_MAX, QUICK_COLOURS_MIN }",
      run: () => ({
        CUSTOM_COLOURS_MAX: quickColours.CUSTOM_COLOURS_MAX,
        DEFAULT_COLOUR_PREFS: quickColours.DEFAULT_COLOUR_PREFS,
        QUICK_COLOURS_MAX: quickColours.QUICK_COLOURS_MAX,
        QUICK_COLOURS_MIN: quickColours.QUICK_COLOURS_MIN,
      }),
      symbol: "QUICK_COLOURS_MAX, QUICK_COLOURS_MIN, CUSTOM_COLOURS_MAX, DEFAULT_COLOUR_PREFS",
    },
    "quickColours.parseHexColour": {
      input: { text: "string (what the user typed)" },
      output: 'string ("#rrggbb", lower case) | null',
      run: (i: In) => quickColours.parseHexColour(i.text),
    },
    "quickColours.isHexColour": {
      input: { value: "unknown" },
      output: "boolean",
      run: (i: In) => quickColours.isHexColour(i.value),
    },
    "quickColours.quickColoursFull": {
      input: { colour: "string", quick: "string[]" },
      output: "boolean",
      run: (i: In) => quickColours.quickColoursFull(i.quick, i.colour),
    },
    "quickColours.quickDropTarget": {
      input: { centres: "number[] (screen x of each swatch, left to right)", full: "boolean", x: "number (screen x)" },
      output: '{ index: number, kind: "insert" | "replace" }',
      run: (i: In) => quickColours.quickDropTarget(i.centres, i.x, i.full),
    },
    "quickColours.dropQuickColour": {
      input: { colour: "string", quick: "string[]", target: '{ index: number, kind: "insert" | "replace" }' },
      output: "string[]",
      run: (i: In) => quickColours.dropQuickColour(i.quick, i.colour, i.target),
    },
    "quickColours.moveQuickColour": {
      input: { from: "number", quick: "string[]", to: "number (a gap: 0 … length)" },
      output: "string[]",
      run: (i: In) => quickColours.moveQuickColour(i.quick, i.from, i.to),
    },
    "quickColours.removeQuickColour": {
      input: { index: "number", quick: "string[]" },
      output: "string[]",
      run: (i: In) => quickColours.removeQuickColour(i.quick, i.index),
    },
    "quickColours.addCustomColour": {
      input: { colour: "string", custom: "string[]" },
      output: "string[]",
      run: (i: In) => quickColours.addCustomColour(i.custom, i.colour),
    },
    "quickColours.editCustomColour": {
      input: { colour: "string", custom: "string[]", index: "number" },
      output: "string[]",
      run: (i: In) => quickColours.editCustomColour(i.custom, i.index, i.colour),
    },
    "quickColours.removeCustomColour": {
      input: { custom: "string[]", index: "number" },
      output: "string[]",
      run: (i: In) => quickColours.removeCustomColour(i.custom, i.index),
    },
    "quickColours.normalizeColourPrefs": {
      input: { value: "unknown (stored or server preferences)" },
      output: "{ custom: string[], quick: string[] }",
      run: (i: In) => quickColours.normalizeColourPrefs(i.value),
    },
  }),
];
