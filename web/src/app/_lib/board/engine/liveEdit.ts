// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Board } from "../types";
import type { BoardEngine } from "./BoardEngine";

/**
 * A drag that changes some items as it goes (moving or resizing a
 * selection, a text box or an image). Every frame is computed by the caller
 * from the board as it was when the drag began (`start`); only the dragged
 * items are taken from that result, so changes other devices make to other
 * items meanwhile are kept. Releasing records one undo step, only if
 * something changed; a cancel (or an undo/redo mid-drag) puts the dragged
 * items back (spec §9.6, §9.7, §10.5, §18.6).
 */
export class LiveEdit {
  readonly start: Board;
  private done = false;
  private readonly ids: Set<string>;
  private readonly release: () => void;

  constructor(private readonly engine: BoardEngine, ids: Iterable<string>) {
    // A typing session in progress is recorded first, as its own step.
    engine.endGroup();
    this.start = engine.board;
    this.ids = new Set(ids);
    this.release = engine.onInterrupt(() => this.cancel());
  }

  update(next: Board) {
    if (!this.done) this.engine.setLiveBoard(takeItems(this.engine.board, next, this.ids));
  }

  finish() {
    if (this.done) return;
    this.done = true;
    this.release();
    this.engine.commit(this.engine.board);
  }

  cancel() {
    if (this.done) return;
    this.done = true;
    this.release();
    this.engine.setLiveBoard(takeItems(this.engine.board, this.start, this.ids));
  }
}

/** `board` with the items named in `ids` replaced by their versions in `from`. */
export function takeItems(board: Board, from: Board, ids: Set<string>): Board {
  const pick = <T extends { id: string }>(list: T[], source: T[]): T[] => {
    if (!list.some((item) => ids.has(item.id))) return list;
    const byId = new Map(source.filter((item) => ids.has(item.id)).map((item) => [item.id, item]));
    return list.map((item) => byId.get(item.id) ?? item);
  };
  const next = {
    ...board,
    images: pick(board.images, from.images),
    strokes: pick(board.strokes, from.strokes),
    texts: pick(board.texts, from.texts),
  };
  return next.images === board.images && next.strokes === board.strokes && next.texts === board.texts
    ? board
    : next;
}
