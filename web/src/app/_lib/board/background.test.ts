// SPDX-License-Identifier: AGPL-3.0-or-later

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BoardReplica } from "../sync/board-replica";
import {
  BACKGROUND_ID,
  DEFAULT_BACKGROUND,
  isLightColor,
  LIGHT_BOARD_INK,
  parseBackground,
  shownInk,
  shownStroke,
  type BoardBackground,
} from "./background";
import { BoardEngine } from "./engine/BoardEngine";
import { emptyBoard, type Board, type Stroke } from "./types";

const DEVICE = "00000000000000a1";
const OTHER = "00000000000000b2";
const dot = (id: string, color = "#ffffff"): Stroke => ({
  brush: "pen",
  color,
  geometry: { kind: "freehand", points: [{ x: 1, y: 2 }] },
  id,
  opacity: 1,
  precision: 3,
  width: 1.5,
});
const cream: BoardBackground = { ...DEFAULT_BACKGROUND, color: "#f6f0e1", pattern: "lined" };

describe("background colours (spec §13)", () => {
  it("light is where black contrasts more than white", () => {
    for (const light of ["#ffffff", "#f6f0e1", "#FFDE59", "#C8F169", "#b9adff", "#cccccc", "#aaa", "#777777"]) expect(isLightColor(light), light).toBe(true);
    for (const dark of ["#000000", "#333B61", "#333b61", "#171C38", "#2a3160", "#0e1020", "#555555", "#2563eb"]) expect(isLightColor(dark), dark).toBe(false);
    expect(isLightColor("not a colour")).toBe(false);
  });

  it("default white ink shows near-black on light paper; nothing else changes", () => {
    expect(shownInk("#ffffff", true)).toBe(LIGHT_BOARD_INK);
    expect(shownInk("#FFFFFF", true)).toBe(LIGHT_BOARD_INK);
    expect(shownInk("#ffffff", false)).toBe("#ffffff");
    expect(shownInk("#fffffe", true)).toBe("#fffffe");
    expect(shownInk("#e4572e", true)).toBe("#e4572e");
    const stroke = { ...dot("1111111111111111"), fill: "#ffffff" };
    expect(shownStroke(stroke, true)).toEqual({ ...stroke, color: LIGHT_BOARD_INK, fill: LIGHT_BOARD_INK });
    const coloured = dot("1111111111111111", "#2563eb");
    expect(shownStroke(coloured, true)).toBe(coloured);
    expect(shownStroke(stroke, false)).toBe(stroke);
  });

  it("parses only well-formed backgrounds", () => {
    expect(parseBackground(cream)).toEqual(cream);
    expect(parseBackground({ ...cream, color: "#ffffff80" })).toBeNull();
    expect(parseBackground({ ...cream, pattern: "staff" })).toBeNull();
    expect(parseBackground({ ...cream, lineOpacity: 2 })).toBeNull();
    expect(parseBackground(null)).toBeNull();
  });
});

describe("the background record (board-format §6.4)", () => {
  it("a board without a background writes none; one with it writes one record with the fixed id", () => {
    const replica = new BoardReplica(DEVICE);
    expect(replica.commit({ ...emptyBoard(), strokes: [dot("1111111111111111")] }).map((record) => record.id)).toEqual(["1111111111111111"]);
    const changed = replica.commit({ ...replica.board(), background: cream });
    expect(changed).toEqual([{ c: 2, d: cream, id: BACKGROUND_ID, k: "background", oc: 2, op: DEVICE, p: DEVICE }]);
    expect(replica.board().background).toEqual(cream);
    // The same again: nothing to send.
    expect(replica.commit(replica.board())).toEqual([]);
  });

  it("is never deleted: a board without it (clear, an old step) writes the default back", () => {
    const replica = new BoardReplica(DEVICE);
    replica.commit({ ...emptyBoard(), background: cream });
    const changed = replica.commit(emptyBoard());
    expect(changed).toHaveLength(1);
    expect(changed[0]).toMatchObject({ d: DEFAULT_BACKGROUND, id: BACKGROUND_ID, k: "background", oc: 1 });
  });

  it("another device's background lands on the live board and in every undo step", () => {
    const replica = new BoardReplica(DEVICE);
    const won = replica.merge([{ c: 5, d: cream, id: BACKGROUND_ID, k: "background", oc: 5, op: OTHER, p: OTHER }]);
    const step: Board = { ...emptyBoard(), strokes: [dot("1111111111111111")] };
    expect(replica.applyTo(step, won, true).background).toEqual(cream);
    expect(replica.applyTo(step, won, false).background).toEqual(cream);
    expect(replica.applyTo(step, won, false).strokes).toBe(step.strokes);
  });
});

describe("BoardEngine.setBackground", () => {
  beforeEach(() => vi.stubGlobal("requestAnimationFrame", () => 0));
  afterEach(() => vi.unstubAllGlobals());

  it("is not an undo step, and undo and redo keep it", () => {
    const engine = new BoardEngine(emptyBoard());
    const commits: Board[] = [];
    engine.sync = { commit: (board) => commits.push(board), saveSoon: () => {} };
    engine.commit({ ...engine.board, strokes: [dot("1111111111111111")] });
    expect(engine.setBackground(cream)).toBe(true);
    expect(commits.at(-1)?.background).toEqual(cream);
    expect(engine.state.canRedo).toBe(false);
    engine.undo();
    expect(engine.board.strokes).toEqual([]);
    expect(engine.board.background).toEqual(cream);
    engine.redo();
    expect(engine.board.background).toEqual(cream);
    // The same background again changes nothing.
    expect(engine.setBackground({ ...cream })).toBe(false);
  });

  it("the Grid tile switches the pattern off (Blank) and back, keeping the pattern", () => {
    const engine = new BoardEngine({ ...emptyBoard(), background: cream });
    expect(engine.state.grid).toBe(true);
    engine.toggleGrid();
    expect(engine.background).toEqual({ ...cream, grid: false });
    expect(engine.state.grid).toBe(false);
    engine.toggleGrid();
    expect(engine.background).toEqual(cream);
  });

  it("is refused on a read-only board", () => {
    const engine = new BoardEngine(emptyBoard());
    engine.setReadOnly(true);
    expect(engine.setBackground(cream)).toBe(false);
    engine.toggleGrid();
    expect(engine.board.background).toBeUndefined();
  });
});
