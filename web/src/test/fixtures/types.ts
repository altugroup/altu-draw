// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BoardBackground } from "../../app/_lib/board/background";
import type { BoardImage, Stroke, TextBox } from "../../app/_lib/board/types";

/**
 * The shape of `fixtures/boards/*.json`: the engine's board model, plus the
 * fields the binary format needs that the engine does not hold yet
 * (fixtures/README.md).
 */

export type FixtureFile = {
  format: "jpeg" | "png";
  /** Lower-case hex SHA-256 of the file in fixtures/files/. */
  hash: string;
  /** Pixel size of the file. */
  height: number;
  width: number;
};

export type FixtureStroke = Stroke & { precision: number };
export type FixtureImage = BoardImage & { file: FixtureFile };

export type FixtureSync = {
  /** Stamps of every item on the board, any order. */
  records: { c: number; id: string; oc: number; op: string; p: string }[];
  tombstones: { c: number; id: string; p: string }[];
};

export type FixtureBoard = {
  /** The board's background (spec §13); absent = the default. */
  background?: BoardBackground;
  images: FixtureImage[];
  strokes: FixtureStroke[];
  /** Last-writer-wins stamps; absent = one device wrote everything in order. */
  sync?: FixtureSync;
  texts: TextBox[];
  version: 1;
};

export type FixtureSticker = {
  createdAt: number;
  height: number;
  id: string;
  images: FixtureImage[];
  number: number;
  strokes: FixtureStroke[];
  texts: TextBox[];
  width: number;
};

/** The device every fixture without a `sync` block was written by. */
export const FIXTURE_DEVICE = "00000000000000a1";
