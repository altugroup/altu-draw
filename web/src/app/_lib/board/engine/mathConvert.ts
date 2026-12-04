// SPDX-License-Identifier: AGPL-3.0-or-later

import { getLang, STRINGS } from "../../i18n";
import { convertibleStrokes, mathTextBox, replaceWithMath } from "../math/convert";
import { modelInput } from "../math/rasterize";
import type { MathRecognizer } from "../math/recognizer";
import type { BoardEngine } from "./BoardEngine";
import { selectionKey } from "./contentOps";

/**
 * "Convert to math" on the selection (spec §9.7): read the selected
 * handwriting with the on-device recognizer and replace it with a text box
 * holding the LaTeX, as one undo step. Only the selection is read; nothing
 * is converted automatically.
 *
 * Reading takes a moment (and the first time, a download), so the board may
 * change meanwhile. The result is applied only if every selected stroke is
 * still on the board unchanged; otherwise it is dropped with a notice.
 */
export async function convertSelectionToMath(engine: BoardEngine, recognizer: MathRecognizer): Promise<boolean> {
  if (engine.readOnly || engine.state.mathConvert) return false;
  const ids = engine.state.selection;
  const strokes = convertibleStrokes(engine.board, ids);
  const pixels = strokes ? modelInput(strokes) : null;
  if (!strokes || !pixels) return false;
  const key = selectionKey(ids);
  const zoom = engine.camera.zoom;

  engine.ui.set({ mathConvert: { key, phase: "reading", progress: 0 } });
  let latex: string;
  try {
    latex = await recognizer.recognize(pixels, (progress) => {
      engine.ui.set({ mathConvert: { key, phase: progress < 1 ? "loading" : "reading", progress } });
    });
  } catch (error) {
    console.error("Convert to math:", error);
    engine.showNotice(STRINGS[getLang()].mathNoticeFailed);
    return false;
  } finally {
    engine.ui.set({ mathConvert: null });
  }

  if (!latex) {
    engine.showNotice(STRINGS[getLang()].mathNoticeEmpty);
    return false;
  }
  const board = engine.board;
  const unchanged = strokes.every((stroke) => board.strokes.includes(stroke));
  if (!unchanged || engine.readOnly) {
    engine.showNotice(STRINGS[getLang()].mathNoticeChanged);
    return false;
  }
  const box = mathTextBox(strokes, latex, zoom);
  if (!box) return false;
  engine.commit(replaceWithMath(board, strokes, box));
  engine.select([box.id]);
  return true;
}
