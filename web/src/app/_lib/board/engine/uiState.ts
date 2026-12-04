// SPDX-License-Identifier: AGPL-3.0-or-later

import type { AutocompleteOption } from "../math/autocomplete";
import type { Rect } from "../geometry";
import {
  DEFAULT_COLOUR,
  HIGHLIGHTER_STYLE,
  OPACITY,
  SIZE,
  type BrushChoice,
  type ShapeChoice,
  type ToolMode,
} from "../tools";

/** The toolbar's colour, size and opacity. */
export type InkStyle = { color: string; opacity: number; size: number };

/**
 * Where the toolbar's colour, size and opacity are kept (spec §9.4): the
 * highlighter slot while drawing with the highlighter, the default slot for
 * everything else.
 */
export type StyleSlot = "default" | "highlighter";

export const styleSlotFor = (tool: ToolMode, brush: BrushChoice): StyleSlot =>
  tool === "draw" && brush === "highlighter" ? "highlighter" : "default";

/** Both slots at their starting values. */
export const initialStyleSlots = (): Record<StyleSlot, InkStyle> => ({
  default: { color: DEFAULT_COLOUR, opacity: OPACITY.default, size: SIZE.default },
  highlighter: { ...HIGHLIGHTER_STYLE },
});

/**
 * The patch for a tool and/or brush change (spec §9.4). When the change
 * moves to the other slot, the current colour, size and opacity are saved
 * into the slot being left and the new slot's values are loaded; otherwise
 * the patch is returned as it is.
 */
export function switchStyleSlot(
  state: Pick<BoardUiState, "brush" | "color" | "opacity" | "size" | "styleSlots" | "tool">,
  patch: { brush?: BrushChoice; tool?: ToolMode }
): Partial<BoardUiState> {
  const from = styleSlotFor(state.tool, state.brush);
  const to = styleSlotFor(patch.tool ?? state.tool, patch.brush ?? state.brush);
  if (from === to) return { ...patch };
  const styleSlots = {
    ...state.styleSlots,
    [from]: { color: state.color, opacity: state.opacity, size: state.size },
  };
  return { ...patch, ...styleSlots[to], styleSlots };
}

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
  /**
   * "Convert to math" in progress for the selection with this key (spec
   * §9.7): downloading the model (with its progress, 0…1) or reading.
   */
  mathConvert: { key: string; phase: "loading" | "reading"; progress: number } | null;
  /**
   * "Autocomplete" on the selected formula (spec §9.7), for the selection
   * with this key: working out the results (`options` null), or the results
   * offered. `text` is the formula's text they were worked out from.
   */
  mathAutocomplete: { key: string; options: AutocompleteOption[] | null; text: string } | null;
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
  /**
   * The saved colour, size and opacity of each slot. The active slot's
   * entry is stale: its live values are `color`, `size` and `opacity`.
   */
  styleSlots: Record<StyleSlot, InkStyle>;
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
  mathConvert: null,
  mathAutocomplete: null,
  marquee: null,
  notice: null,
  opacity: OPACITY.default,
  savedSticker: null,
  selection: [],
  shape: "freehand",
  size: SIZE.default,
  styleSlots: initialStyleSlots(),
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
