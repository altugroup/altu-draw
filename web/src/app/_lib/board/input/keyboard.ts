// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BrushChoice, ShapeChoice, ToolMode } from "../tools";

/**
 * Keyboard shortcuts (spec §15) as a pure mapping from a key event to a
 * command, applying the spec's check order. Escape's "menu open" case is
 * handled by the menus themselves before this runs.
 */

export type KeyCommand =
  | { type: "escape" }
  | { type: "delete" }
  | { direction: -1 | 1; type: "layer" }
  | { type: "undo" }
  | { type: "redo" }
  | { type: "toggle-hints" }
  | { digit: number; type: "digit" }
  | { tool: Exclude<ToolMode, "text">; type: "tool" }
  | { type: "new-text" }
  | { type: "home" }
  | { brush: BrushChoice; type: "brush" }
  | { shape: ShapeChoice; type: "shape" };

type KeyFacts = {
  altKey: boolean;
  ctrlKey: boolean;
  key: string;
  metaKey: boolean;
  shiftKey: boolean;
};

const LETTERS: Record<string, KeyCommand> = {
  c: { shape: "circle", type: "shape" },
  d: { tool: "draw", type: "tool" },
  f: { shape: "freehand", type: "shape" },
  g: { shape: "triangle", type: "shape" },
  h: { brush: "highlighter", type: "brush" },
  k: { tool: "fill", type: "tool" },
  l: { shape: "line", type: "shape" },
  o: { type: "home" },
  p: { brush: "pen", type: "brush" },
  r: { shape: "rightTriangle", type: "shape" },
  s: { shape: "square", type: "shape" },
  t: { type: "new-text" },
  v: { tool: "select", type: "tool" },
  x: { brush: "eraser", type: "brush" },
};

/** Whether keyboard focus is in a field that takes typing. */
export function isTypingTarget(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  return (
    target instanceof HTMLInputElement ||
    target instanceof HTMLTextAreaElement ||
    target instanceof HTMLSelectElement ||
    target.isContentEditable
  );
}

export function keyCommand(event: KeyFacts, typing: boolean): KeyCommand | null {
  const key = event.key.length === 1 ? event.key.toLowerCase() : event.key;
  const mod = event.metaKey || event.ctrlKey;

  // 1. Escape.
  if (key === "Escape") return { type: "escape" };

  // 5–6. Undo and redo (also while typing, replacing the field's own undo).
  const redo = mod && (key === "y" || (key === "z" && event.shiftKey));
  const undo = mod && key === "z" && !event.shiftKey;

  // 2. Typing guard.
  if (typing) return redo ? { type: "redo" } : undo ? { type: "undo" } : null;

  // 3. Delete.
  if (key === "Backspace" || key === "Delete") return { type: "delete" };
  // 4. Layers.
  if (!mod && !event.altKey && (key === "[" || key === "]")) {
    return { direction: key === "[" ? -1 : 1, type: "layer" };
  }
  if (redo) return { type: "redo" };
  if (undo) return { type: "undo" };
  // 7. Shortcut hints.
  if (event.key === "?") return { type: "toggle-hints" };
  // 8. Any other key with a modifier.
  if (mod || event.altKey) return null;
  // 9. Digits.
  if (/^[0-9]$/.test(key)) return { digit: Number(key), type: "digit" };
  // 10. Letters.
  return LETTERS[key] ?? null;
}
