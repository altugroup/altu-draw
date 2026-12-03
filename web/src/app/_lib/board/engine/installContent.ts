// SPDX-License-Identifier: AGPL-3.0-or-later

import { getStickers } from "../../stickers";
import { StickerDigits } from "../stickerKeys";
import type { BoardEngine } from "./BoardEngine";
import { attachClipboard } from "./clipboardInput";
import { deleteSelection, moveActiveImageLayer, placeSticker } from "./contentOps";
import { fillPressHandler } from "./fillTool";
import type { KeyExtensions } from "./keyboardInput";
import { selectPressHandler } from "./selectTool";
import { createTextAtPointer } from "./textEditing";
import { textPressHandler } from "./textTool";

/**
 * Board content on top of the drawing core: the Select, Fill and Text
 * tools, the keys that act on content (selection delete, layers, sticker
 * numbers, T), copy/paste and file import. Returns the keyboard extensions
 * and a teardown.
 */
export function installContent(
  engine: BoardEngine,
  surface: HTMLElement
): { keys: KeyExtensions; teardown: () => void } {
  engine.registerTool("select", selectPressHandler(engine));
  engine.registerTool("fill", fillPressHandler(engine));
  engine.registerTool("text", textPressHandler(engine));

  const digits = new StickerDigits(
    () => getStickers().map((sticker) => sticker.number),
    (number) => {
      const sticker = getStickers().find((item) => item.number === number);
      if (sticker) placeSticker(engine, sticker, engine.placementPoint());
    }
  );

  const keys: KeyExtensions = {
    deleteSelection: () => deleteSelection(engine),
    digit: (digit) => digits.press(digit),
    layer: (direction) => moveActiveImageLayer(engine, direction),
    newText: () => createTextAtPointer(engine),
  };

  const detachClipboard = attachClipboard(engine, surface);
  return {
    keys,
    teardown: () => {
      digits.reset();
      detachClipboard();
    },
  };
}
