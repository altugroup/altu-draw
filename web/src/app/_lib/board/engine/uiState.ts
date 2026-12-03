// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Rect } from "../geometry";
import { DEFAULT_COLOUR, OPACITY, SIZE, type BrushChoice, type ShapeChoice, type ToolMode } from "../tools";

/**
 * The board's UI-facing state: what the toolbar shows and React renders.
 * Hot input state (camera offset, the stroke being drawn) is deliberately
 * not here; only values whose change should re-render React are.
 *
 * Everything resets each time a canvas opens (spec §20).
 */
export type BoardUiState = {
  /** The image selected for move/resize/layers. */
  activeImageId: string | null;
  brush: BrushChoice;
  canRedo: boolean;
  canUndo: boolean;
  color: string;
  /** The text box being edited. */
  editingTextId: string | null;
  grid: boolean;
  hints: boolean;
  /** The latest import error card (spec §19), or null. */
  importError: string | null;
  /** The import progress card, or null when no import is running. */
  importProgress: string | null;
  /** Import warnings, collected across the files of one import. */
  importWarnings: string[];
  latex: boolean;
  /** The marquee being dragged, in board units, or null. */
  marquee: Rect | null;
  /** The board notice card (spec §19), or null. */
  notice: string | null;
  opacity: number;
  /** The selection that was last saved as a sticker, and its number. */
  savedSticker: { key: string; number: number } | null;
  /** Selected item ids. */
  selection: string[];
  shape: ShapeChoice;
  size: number;
  tool: ToolMode;
  zoom: number;
};

export const initialUiState = (): BoardUiState => ({
  activeImageId: null,
  brush: "pen",
  canRedo: false,
  canUndo: false,
  color: DEFAULT_COLOUR,
  editingTextId: null,
  grid: true,
  hints: false,
  importError: null,
  importProgress: null,
  importWarnings: [],
  latex: true,
  marquee: null,
  notice: null,
  opacity: OPACITY.default,
  savedSticker: null,
  selection: [],
  shape: "freehand",
  size: SIZE.default,
  tool: "draw",
  zoom: 1,
});

/** A minimal external store for `useSyncExternalStore`. */
export class UiStore {
  private state: BoardUiState = initialUiState();
  private readonly listeners = new Set<() => void>();

  get = () => this.state;

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  /** Merge a patch; listeners run only if something actually changed. */
  set(patch: Partial<BoardUiState>) {
    let changed = false;
    for (const key of Object.keys(patch) as (keyof BoardUiState)[]) {
      if (!Object.is(this.state[key], patch[key])) {
        changed = true;
        break;
      }
    }
    if (!changed) return;
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners) listener();
  }
}
