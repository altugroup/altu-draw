// SPDX-License-Identifier: AGPL-3.0-or-later

import { getLang, STRINGS } from "../../i18n";
import { autocompletableBox, autocompleteBox, mathSource, type AutocompleteOption } from "../math/autocomplete";
import type { BoardEngine } from "./BoardEngine";
import { selectionKey } from "./contentOps";

/**
 * "Autocomplete" on the selected formula (spec §9.7): work out what it can
 * be completed with, on the device, and add the result the user picks under
 * it as one undo step. Nothing is completed without being asked.
 */

/** The computer algebra, loaded the first time it is needed (it is large). */
export type AutocompleteEngine = { autocompleteOptions(source: string): AutocompleteOption[] | null };
const loadCas = (): Promise<AutocompleteEngine> => import("../math/cas");

/** The notices, in the UI language (`web/src/app/_lib/i18n.ts`). */
const notices = () => {
  const t = STRINGS[getLang()];
  return {
    changed: t.autocompleteNoticeChanged,
    failed: t.autocompleteNoticeFailed,
    nothing: t.autocompleteNoticeNothing,
    unreadable: t.autocompleteNoticeUnreadable,
  };
};

/** Work out the results for the selected formula and offer them (or say why there are none). */
export async function openAutocomplete(engine: BoardEngine, load: () => Promise<AutocompleteEngine> = loadCas) {
  const ids = engine.state.selection;
  const box = autocompletableBox(engine.board, ids);
  const key = selectionKey(ids);
  if (!box || engine.readOnly || engine.state.mathAutocomplete?.key === key) return;
  const source = mathSource(box.text) ?? "";
  engine.ui.set({ mathAutocomplete: { key, options: null, text: box.text } });

  let options: AutocompleteOption[] | null;
  try {
    const cas = await load();
    options = cas.autocompleteOptions(source);
  } catch (error) {
    console.error("Autocomplete:", error);
    engine.ui.set({ mathAutocomplete: null });
    engine.showNotice(notices().failed);
    return;
  }
  // Closed meanwhile (another selection, Escape, a press elsewhere).
  if (engine.state.mathAutocomplete?.key !== key) return;
  if (!options || options.length === 0) {
    engine.ui.set({ mathAutocomplete: null });
    engine.showNotice(options ? notices().nothing : notices().unreadable);
    return;
  }
  engine.ui.set({ mathAutocomplete: { key, options, text: box.text } });
}

/** Close the results without adding one. */
export function closeAutocomplete(engine: BoardEngine) {
  if (engine.state.mathAutocomplete) engine.ui.set({ mathAutocomplete: null });
}

/**
 * Add the chosen result in a new box under the formula, as one undo step,
 * and select it. Refused if the formula changed since the results were
 * worked out.
 */
export function applyAutocomplete(engine: BoardEngine, option: AutocompleteOption): boolean {
  const offer = engine.state.mathAutocomplete;
  engine.ui.set({ mathAutocomplete: null });
  if (!offer || engine.readOnly) return false;
  const box = autocompletableBox(engine.board, engine.state.selection);
  if (!box || selectionKey([box.id]) !== offer.key || box.text !== offer.text) {
    engine.showNotice(notices().changed);
    return false;
  }
  const shown = engine.hitBoard.texts.find((item) => item.id === box.id)?.height ?? box.height;
  const result = autocompleteBox(box, shown, option.line);
  const board = engine.board;
  engine.commit({ ...board, texts: [...board.texts, result] });
  engine.select([result.id]);
  return true;
}
