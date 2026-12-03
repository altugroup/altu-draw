// SPDX-License-Identifier: AGPL-3.0-or-later

import { GestureTracker } from "../input/gestures";
import { installPalmGuard } from "../input/palmGuard";
import type { BoardEngine } from "./BoardEngine";
import { CanvasInput } from "./canvasInput";
import { installContent } from "./installContent";
import { attachKeyboard, type KeyExtensions } from "./keyboardInput";
import type { LayerCanvases } from "./renderer";
import { attachSurfaceInput } from "./surfaceInput";

export type BoardElements = LayerCanvases & {
  /** The brush preview circle. */
  preview: HTMLElement;
  /** The element holding the canvases; owns pan, pinch and wheel. */
  surface: HTMLElement;
};

/**
 * Connect an engine to its DOM: renderer canvases, canvas input, surface
 * gestures, keyboard and the toolbar palm guard. Returns the teardown.
 */
export function mountBoard(
  engine: BoardEngine,
  elements: BoardElements,
  keyExtensions: () => KeyExtensions = () => ({})
): () => void {
  const canvasInput: { current: CanvasInput | null } = { current: null };
  const gestures = new GestureTracker({
    abortFingerAction: () => canvasInput.current?.abortFingerAction(),
    getCamera: () => engine.camera,
    hasNonFingerAction: () => canvasInput.current?.hasNonFingerAction() ?? false,
    isClaimed: (id) => canvasInput.current?.isClaimed(id) ?? false,
    setCamera: (camera) => engine.setCamera(camera),
  });
  const input = new CanvasInput(engine, gestures);
  canvasInput.current = input;

  engine.renderer.attach({
    board: elements.board,
    front: elements.front,
    live: elements.live,
  });
  engine.preview.attach(elements.preview);
  engine.setInterruptHandler(() => input.interrupt());

  const content = installContent(engine, elements.surface);
  const teardown = [
    input.attach(elements.board),
    attachSurfaceInput(elements.surface, engine, gestures),
    attachKeyboard(engine, () => ({ ...content.keys, ...keyExtensions() })),
    installPalmGuard(),
    content.teardown,
  ];

  return () => {
    for (const remove of teardown) remove();
    input.interrupt();
    engine.setInterruptHandler(() => {});
    engine.preview.attach(null);
    engine.renderer.detach();
  };
}
