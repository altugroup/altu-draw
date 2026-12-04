// SPDX-License-Identifier: AGPL-3.0-or-later

import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { normalizeBoard } from "../../app/_lib/board/validate";
import { fixturePath, listFixtures } from "../fixtures";
import { checkOrWrite, itemPerLine } from "./output";
import { FIXTURE_FILES, fileName, legacyBoard, sampleBoards, sampleStickers } from "./sampleBoards";

/**
 * Writes (with UPDATE_FIXTURES=1) or verifies fixtures/boards, fixtures/
 * stickers and fixtures/legacy. The boards are in the engine's JSON model.
 */

const boards = sampleBoards();

describe("sample boards", () => {
  it("image files are named by their SHA-256", () => {
    for (const file of FIXTURE_FILES) {
      const bytes = readFileSync(fixturePath("files", fileName(file)));
      expect(createHash("sha256").update(bytes).digest("hex")).toBe(file.hash);
    }
  });

  for (const [name, board] of Object.entries(boards)) {
    it(`${name}.json is current and a valid engine board`, () => {
      const { background, images, strokes, texts, version, sync } = board;
      checkOrWrite(
        `boards/${name}.json`,
        itemPerLine({ version, ...(background ? { background } : {}), strokes, texts, images, ...(sync ? { sync } : {}) })
      );
      // Nothing is dropped by the engine's own validation.
      const normal = normalizeBoard(JSON.parse(JSON.stringify(board)));
      expect(normal.strokes.length).toBe(strokes.length);
      expect(normal.texts.length).toBe(texts.length);
      expect(normal.images.length).toBe(images.length);
      expect(normal.background).toEqual(background);
      const ids = [...strokes, ...texts, ...images].map((item) => item.id);
      expect(new Set(ids).size).toBe(ids.length);
    });
  }

  it("no stray board files", () => {
    expect(listFixtures("boards")).toEqual(Object.keys(boards).sort().map((name) => `${name}.json`));
  });

  it("stickers and the legacy board are current", () => {
    for (const [name, sticker] of Object.entries(sampleStickers())) {
      const { createdAt, height, id, images, number, strokes, texts, width } = sticker;
      checkOrWrite(`stickers/${name}.json`, itemPerLine({ id, number, width, height, createdAt, strokes, texts, images }));
    }
    checkOrWrite("legacy/board-v1.json", `${JSON.stringify(legacyBoard(), null, 1)}\n`);
  });
});
