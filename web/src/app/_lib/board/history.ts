// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Board } from "./types";

/**
 * Linear, item-scoped undo history (spec §12, spec/collaboration.md §5).
 *
 * Step 0 is the board as it was opened, so the first change can be undone.
 * The history stores whole boards: step `i`'s change set is the items that
 * differ (by identity) between board `i − 1` and board `i`, each with its
 * value before and after. States are immutable boards whose unchanged items
 * are shared between steps, so keeping 200 of them is cheap.
 *
 * Undo and redo apply only the step's items to the live board, skipping
 * items another device has written since (foreign). A change from another
 * device is folded in with `fold`: every item it touched leaves every
 * step's change set, and steps left empty are dropped.
 */

export const MAX_UNDO_STEPS = 200;

const LISTS = ["strokes", "texts", "images"] as const;

type Item = { id: string };

/** Same items in the same order (by identity): nothing changed. */
export function sameBoard(a: Board, b: Board): boolean {
  if (a === b) return true;
  const same = <T>(x: T[], y: T[]) =>
    x === y || (x.length === y.length && x.every((item, index) => item === y[index]));
  return same(a.strokes, b.strokes) && same(a.texts, b.texts) && same(a.images, b.images);
}

/** Add to `into` the ids whose item differs (by identity) between two lists: changed, added or removed. */
function changedIds(from: readonly Item[], to: readonly Item[], into: Set<string>) {
  if (from === to) return;
  // The usual case: items replaced in place (a remote edit, an undo step).
  if (from.length === to.length) {
    let inPlace = true;
    for (let index = 0; index < from.length && inPlace; index += 1) {
      if (from[index] === to[index]) continue;
      if (from[index].id === to[index].id) into.add(from[index].id);
      else inPlace = false;
    }
    if (inPlace) return;
  }
  const before = new Map(from.map((item) => [item.id, item]));
  for (const item of to) {
    if (before.get(item.id) !== item) into.add(item.id);
    before.delete(item.id);
  }
  for (const id of before.keys()) into.add(id);
}

/**
 * `live` with the items `ids` set to what they are in `target`: removed when
 * `target` lacks them, replaced in place when on the board, otherwise
 * inserted at their place in `target`'s paint order (before the next item of
 * `target` that is on the board). Returns `live` itself when nothing changed.
 */
function restoreList<T extends Item>(live: T[], target: T[], ids: Set<string>): T[] {
  const wanted = new Map<string, T>();
  for (const item of target) if (ids.has(item.id)) wanted.set(item.id, item);
  const kept: T[] = [];
  for (const item of live) {
    if (!ids.has(item.id)) kept.push(item);
    else if (wanted.has(item.id)) {
      kept.push(wanted.get(item.id)!);
      wanted.delete(item.id);
    }
  }
  let result = kept;
  if (wanted.size > 0) {
    const present = new Set(kept.map((item) => item.id));
    const insertBefore = new Map<string, T[]>();
    let pending: T[] = [];
    for (const item of target) {
      if (wanted.has(item.id)) pending.push(item);
      else if (present.has(item.id) && pending.length > 0) {
        insertBefore.set(item.id, pending);
        pending = [];
      }
    }
    result = [];
    for (const item of kept) {
      const before = insertBefore.get(item.id);
      if (before) result.push(...before);
      result.push(item);
    }
    result.push(...pending);
  }
  return result.length === live.length && result.every((item, index) => item === live[index]) ? live : result;
}

export class History {
  private steps: Board[];
  private index = 0;
  /**
   * Bumped by every push, amend, undo and redo, by a rewrite, and by a fold
   * that removed the current step (not by a rebase), so a caller can tell
   * whether the current step is still the one it recorded.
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

  /**
   * Undo the current step on `live` (collaboration §5.4): only the step's
   * items change back, and items `isForeign` names keep what the other
   * device wrote. Returns the new live board, or null with nothing to undo.
   */
  undo(live: Board = this.current, isForeign: (id: string) => boolean = () => false): Board | null {
    if (!this.canUndo) return null;
    const board = this.restore(live, this.steps[this.index], this.steps[this.index - 1], isForeign);
    this.index -= 1;
    this.revision += 1;
    return board;
  }

  /** Redo the next step on `live`, as `undo` does. */
  redo(live: Board = this.current, isForeign: (id: string) => boolean = () => false): Board | null {
    if (!this.canRedo) return null;
    const board = this.restore(live, this.steps[this.index], this.steps[this.index + 1], isForeign);
    this.index += 1;
    this.revision += 1;
    return board;
  }

  /** `live` with the items that differ between `from` and `to` set as in `to`, foreign ones skipped. */
  private restore(live: Board, from: Board, to: Board, isForeign: (id: string) => boolean): Board {
    let next = live;
    for (const list of LISTS) {
      const ids = new Set<string>();
      changedIds(from[list], to[list], ids);
      for (const id of ids) if (isForeign(id)) ids.delete(id);
      if (ids.size === 0) continue;
      const items = restoreList<Item>(live[list], to[list], ids);
      if (items !== live[list]) next = { ...next, [list]: items };
    }
    // Usually the result is the stored step itself: keep that very board.
    return sameBoard(next, to) && next.background === to.background ? to : next;
  }

  /**
   * Fold a change from another device into history (collaboration §5.3).
   * `apply` puts the records that won on a board, as on the live board;
   * `live` is the live board after it. Every item the change touched leaves
   * every step's change set (each step takes the live board's item), and a
   * step left with no change is removed, `k` moving down for each one at or
   * before it. Remote creations thus never enter a change set.
   */
  fold(apply: (board: Board) => Board, live: Board) {
    const applied = this.steps.map(apply);
    const touched = new Set<string>();
    applied.forEach((board, index) => {
      for (const list of LISTS) changedIds(this.steps[index][list], board[list], touched);
    });
    const liveItems = new Map<string, Item>();
    if (touched.size > 0) {
      for (const list of LISTS) for (const item of live[list]) if (touched.has(item.id)) liveItems.set(item.id, item);
    }
    // The same item in every step and on the live board (identity is what
    // tells a change set apart), the background too.
    const unified = applied.map((board, index) => {
      let next = board;
      for (const list of LISTS) {
        const items = next[list] as Item[];
        if (items === this.steps[index][list]) continue;
        const swap = (item: Item) => (touched.has(item.id) ? (liveItems.get(item.id) ?? item) : item);
        if (items.some((item) => swap(item) !== item)) next = { ...next, [list]: items.map(swap) };
      }
      if (live.background !== undefined && next.background !== this.steps[index].background) {
        next = { ...next, background: live.background };
      }
      return next;
    });
    const steps: Board[] = [];
    let index = 0;
    let currentRemoved = false;
    unified.forEach((board, original) => {
      const previous = steps[steps.length - 1];
      const keep = !previous || !sameBoard(previous, board);
      if (keep) steps.push(board);
      if (original === this.index) {
        index = steps.length - 1;
        currentRemoved = !keep;
      }
    });
    this.steps = steps;
    this.index = index;
    if (currentRemoved) this.revision += 1;
  }

  /**
   * Apply `apply` to every step without touching change sets, for what is
   * the same in every step (the background, spec §12). `isCurrent` is true
   * for the step the board is on.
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
