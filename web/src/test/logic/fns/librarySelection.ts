// SPDX-License-Identifier: AGPL-3.0-or-later

import * as selection from "../../../app/_lib/store/librarySelection";
import { area, type FnSpec, type In } from "../harness";

/** Selecting several items in the library and moving them (spec §17.2 "Selecting several"). */
export const LIBRARY_SELECTION_FNS: FnSpec[] = [
  ...area("library", "_lib/store/librarySelection.ts", {
    "librarySelection.toggleSelected": {
      input: { id: "string", selected: "string[] (ids, in the order they were selected)" },
      output: "string[]",
      run: (i: In) => selection.toggleSelected(i.selected, i.id),
    },
    "librarySelection.selectRange": {
      input: {
        anchor: "string | null (the last item clicked without Shift)",
        order: "string[] (the page's items in the order shown)",
        selected: "string[]",
        target: "string (the Shift-clicked item)",
      },
      output: "string[] (in page order)",
      run: (i: In) => selection.selectRange(i.order, i.selected, i.anchor, i.target),
    },
    "librarySelection.selectionRoots": {
      input: { ids: "string[] (selected)", items: "LibraryItem[] (the whole library)" },
      notes: "Where an item sits is resolveParent's answer (a loop or a deleted parent is the top level).",
      output: "string[]",
      run: (i: In) => selection.selectionRoots(i.ids, i.items),
    },
    "librarySelection.movePlan": {
      input: { ids: "string[] (selected)", items: "LibraryItem[]", target: "string | null (a folder id; null = the top level)" },
      output: "string[] | null (null = refused)",
      run: (i: In) => selection.movePlan(i.ids, i.target, i.items),
    },
    "librarySelection.dropVerdict": {
      input: { ids: "string[] (selected)", items: "LibraryItem[]", target: "string | null" },
      output: "\"move\" | \"none\" | \"invalid\"",
      run: (i: In) => selection.dropVerdict(i.ids, i.target, i.items),
    },
  }),
];
