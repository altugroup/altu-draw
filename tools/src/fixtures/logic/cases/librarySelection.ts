// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";

/** Selecting several items in the library and moving them (spec §17.2 "Selecting several"). */

const lib = (id: string, kind: "folder" | "canvas", parentId: string | null) => ({ createdAt: 1, id, kind, name: id, parentId, sortOrder: 0 });

/**
 * A small library:
 *   top: A (folder) ⊃ A1 (folder) ⊃ a1x (canvas); A ⊃ a (canvas); B (folder); c, d (canvases)
 *   L (folder) and M (folder) inside each other (a loop two devices made): both sit at the top level.
 *   o (canvas) in a deleted folder: sits at the top level.
 */
const LIBRARY = [
  lib("A", "folder", null),
  lib("A1", "folder", "A"),
  lib("a1x", "canvas", "A1"),
  lib("a", "canvas", "A"),
  lib("B", "folder", null),
  lib("c", "canvas", null),
  lib("d", "canvas", null),
  lib("L", "folder", "M"),
  lib("M", "folder", "L"),
  lib("o", "canvas", "gone"),
];

const ORDER = ["A", "B", "c", "d", "e"];

export const LIBRARY_SELECTION_GROUPS: Group[] = [
  {
    fn: "librarySelection.toggleSelected",
    cases: [
      { name: "adds at the end", input: { id: "c", selected: ["A", "d"] } },
      { name: "removes", input: { id: "A", selected: ["A", "d"] } },
      { name: "from nothing", input: { id: "B", selected: [] } },
      { name: "the last one leaves", input: { id: "B", selected: ["B"] } },
    ],
  },
  {
    fn: "librarySelection.selectRange",
    cases: [
      { name: "down from the anchor", input: { anchor: "B", order: ORDER, selected: ["B"], target: "d" } },
      { name: "up from the anchor", input: { anchor: "d", order: ORDER, selected: ["d"], target: "A" } },
      { name: "keeps what was selected outside the range", input: { anchor: "c", order: ORDER, selected: ["A", "c"], target: "e" } },
      { name: "no anchor: only the target", input: { anchor: null, order: ORDER, selected: [], target: "c" } },
      { name: "anchor not on the page: only the target", input: { anchor: "zz", order: ORDER, selected: ["A"], target: "d" } },
      { name: "anchor is the target", input: { anchor: "c", order: ORDER, selected: [], target: "c" } },
      { name: "target not on the page: unchanged, in page order", input: { anchor: "A", order: ORDER, selected: ["d", "A"], target: "zz" } },
      { name: "the result is in page order", input: { anchor: "e", order: ORDER, selected: ["e", "A"], target: "c" } },
      { name: "selected ids from another page are dropped", input: { anchor: "A", order: ORDER, selected: ["elsewhere"], target: "B" } },
    ],
  },
  {
    fn: "librarySelection.selectionRoots",
    cases: [
      { name: "loose items keep their order", input: { ids: ["d", "c", "B"], items: LIBRARY } },
      { name: "an item inside a selected folder goes with it", input: { ids: ["a", "A", "c"], items: LIBRARY } },
      { name: "two levels down goes with the top folder", input: { ids: ["a1x", "A1", "A"], items: LIBRARY } },
      { name: "a folder inside a selected folder goes with it", input: { ids: ["A1", "A"], items: LIBRARY } },
      { name: "an item deep inside without its folders stays", input: { ids: ["a1x", "c"], items: LIBRARY } },
      { name: "duplicates once", input: { ids: ["c", "c"], items: LIBRARY } },
      { name: "unknown ids are left out", input: { ids: ["c", "gone", "zz"], items: LIBRARY } },
      { name: "a folder loop: both sit at the top level, both are roots", input: { ids: ["L", "M"], items: LIBRARY } },
      { name: "an item under a deleted folder is a root", input: { ids: ["o"], items: LIBRARY } },
      { name: "nothing selected", input: { ids: [], items: LIBRARY } },
    ],
  },
  {
    fn: "librarySelection.movePlan",
    cases: [
      { name: "boards into a folder", input: { ids: ["c", "d"], items: LIBRARY, target: "B" } },
      { name: "a folder into another", input: { ids: ["A"], items: LIBRARY, target: "B" } },
      { name: "what is there already is skipped", input: { ids: ["a", "c"], items: LIBRARY, target: "A" } },
      { name: "everything is there already: nothing", input: { ids: ["c", "d"], items: LIBRARY, target: null } },
      { name: "to the top level", input: { ids: ["a", "a1x", "c"], items: LIBRARY, target: null } },
      { name: "a folder into itself is refused", input: { ids: ["c", "B"], items: LIBRARY, target: "B" } },
      { name: "a folder into its own subfolder is refused", input: { ids: ["A"], items: LIBRARY, target: "A1" } },
      { name: "a folder two levels above the target is refused", input: { ids: ["d", "A"], items: LIBRARY, target: "A1" } },
      { name: "a subfolder into its parent's sibling", input: { ids: ["A1"], items: LIBRARY, target: "B" } },
      { name: "contents of a selected folder are not moved on their own", input: { ids: ["A", "a", "c"], items: LIBRARY, target: "B" } },
      { name: "into a subfolder of a folder that is not selected", input: { ids: ["c"], items: LIBRARY, target: "A1" } },
      { name: "the target is a board: refused", input: { ids: ["d"], items: LIBRARY, target: "c" } },
      { name: "the target is unknown: refused", input: { ids: ["d"], items: LIBRARY, target: "gone" } },
      { name: "into one folder of a loop", input: { ids: ["c"], items: LIBRARY, target: "L" } },
      { name: "a loop folder into the other one is refused", input: { ids: ["M"], items: LIBRARY, target: "L" } },
      { name: "a board from under a deleted folder to the top level: already there", input: { ids: ["o"], items: LIBRARY, target: null } },
      { name: "nothing selected", input: { ids: [], items: LIBRARY, target: "B" } },
    ],
  },
  {
    fn: "librarySelection.dropVerdict",
    cases: [
      { name: "move", input: { ids: ["c", "d"], items: LIBRARY, target: "A" } },
      { name: "none: already there", input: { ids: ["a"], items: LIBRARY, target: "A" } },
      { name: "invalid: into itself", input: { ids: ["A", "c"], items: LIBRARY, target: "A" } },
      { name: "invalid: into its own child", input: { ids: ["A"], items: LIBRARY, target: "A1" } },
      { name: "move: the top level", input: { ids: ["a"], items: LIBRARY, target: null } },
      { name: "none: nothing selected", input: { ids: [], items: LIBRARY, target: null } },
    ],
  },
];
