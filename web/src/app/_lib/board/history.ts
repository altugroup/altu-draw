// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Board } from "./types";

/**
 * Linear undo history of board states (spec §12).
 *
 * Step 0 is the board as it was opened, so the first change can be undone.
 * States are immutable boards whose unchanged items are shared between
 * steps, so keeping 200 of them is cheap.
 */

export const MAX_UNDO_STEPS = 200;

/** Same items in the same order (by identity): nothing changed. */
export function sameBoard(a: Board, b: Board): boolean {
  if (a === b) return true;
  const same = <T>(x: T[], y: T[]) =>
    x === y || (x.length === y.length && x.every((item, index) => item === y[index]));
  return same(a.strokes, b.strokes) && same(a.texts, b.texts) && same(a.images, b.images);
}

export class History {
  private steps: Board[];
  private index = 0;
  /**
   * Bumped by every push, amend, undo and redo (not by a rebase), so a
   * caller can tell whether the current step is still the one it recorded.
   */
  private revision = 0;

  constructor(initial: Board) {
    this.steps = [initial];
  }

  get current(): Board {
    return this.steps[this.index];
  }

  get canUndo() {
    return this.index > 0;
  }

  get canRedo() {
    return this.index < this.steps.length - 1;
  }

  get version() {
    return this.revision;
  }

  /** Record a new state. Drops redo steps. Returns false for no change. */
  push(board: Board): boolean {
    if (sameBoard(board, this.current)) return false;
    this.steps = this.steps.slice(0, this.index + 1);
    this.steps.push(board);
    if (this.steps.length > MAX_UNDO_STEPS + 1) {
      this.steps.splice(0, this.steps.length - (MAX_UNDO_STEPS + 1));
    }
    this.index = this.steps.length - 1;
    this.revision += 1;
    return true;
  }

  /**
   * Replace the current step with `board`, so a change that keeps going
   * (a typing session) stays one step. Drops redo steps. If the result is
   * the same as the step before, the step disappears (no empty steps).
   * Returns what happened: "unchanged", "amended", or "removed" when the
   * step folded back into the one before it.
   */
  amend(board: Board): "amended" | "removed" | "unchanged" {
    if (sameBoard(board, this.current)) return "unchanged";
    if (this.index === 0) return this.push(board) ? "amended" : "unchanged";
    this.steps = this.steps.slice(0, this.index + 1);
    this.revision += 1;
    if (sameBoard(board, this.steps[this.index - 1])) {
      this.steps.pop();
      this.index -= 1;
      return "removed";
    }
    this.steps[this.index] = board;
    return "amended";
  }

  undo(): Board | null {
    if (!this.canUndo) return null;
    this.index -= 1;
    this.revision += 1;
    return this.current;
  }

  redo(): Board | null {
    if (!this.canRedo) return null;
    this.index += 1;
    this.revision += 1;
    return this.current;
  }

  /**
   * Fold a remote change into every step (spec §12): `isCurrent` is true for
   * the step the board is on, false for the rest, so undo only walks back
   * this device's own work.
   */
  rebase(apply: (board: Board, isCurrent: boolean) => Board) {
    this.steps = this.steps.map((board, index) => apply(board, index === this.index));
  }

  /**
   * Apply `change` to every step, then merge neighbouring steps that became
   * identical, so the change never leaves an empty undo step behind (used
   * to drop abandoned empty text boxes, spec §9.6).
   */
  rewriteAll(change: (board: Board) => Board) {
    const rewritten = this.steps.map(change);
    const steps: Board[] = [];
    let index = 0;
    rewritten.forEach((board, original) => {
      const previous = steps[steps.length - 1];
      if (!previous || !sameBoard(previous, board)) steps.push(board);
      if (original === this.index) index = steps.length - 1;
    });
    this.steps = steps;
    this.index = index;
    this.revision += 1;
  }
}
