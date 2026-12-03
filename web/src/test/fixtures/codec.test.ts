// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { describe, expect, it } from "vitest";
import { bytesEqual, decodeMessage, deflateMessage, encodeContent, encodeSnapshot, inflateMessage } from "../../app/_lib/codec";
import { messageToJson, plain } from "../codec/jsonModel";
import { vectorFiles } from "../codec/vectors";
import { fixturePath } from "../fixtures";
import { checkOrWrite, UPDATE } from "./output";
import { sampleBoards, sampleStickers } from "./sampleBoards";
import { fixtureItems, fixtureRecords } from "./toRecords";
import type { FixtureBoard } from "./types";

/**
 * Writes (with UPDATE_FIXTURES=1) or verifies fixtures/codec: the JSON
 * vectors and the encoded sample boards and stickers.
 */

/** Decoded models are only written for boards up to this many points. */
const DECODED_JSON_MAX_POINTS = 6000;

/**
 * The DEFLATE form depends on the compressor, so it is not compared byte
 * for byte: the file must inflate to the canonical message.
 */
async function checkOrWriteDeflated(relative: string, canonical: Uint8Array) {
  const path = fixturePath(relative);
  const current = existsSync(path) ? new Uint8Array(readFileSync(path)) : null;
  const good = current !== null && bytesEqual(await inflateMessage(current), canonical);
  if (UPDATE && !good) {
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, await deflateMessage(canonical));
    return;
  }
  expect(good, `${relative} is missing or stale; run \`pnpm fixtures\``).toBe(true);
}

const pointCount = (board: Pick<FixtureBoard, "strokes">) =>
  board.strokes.reduce((sum, stroke) => sum + ("points" in stroke.geometry ? stroke.geometry.points.length : 0), 0);

/** The board as today's app stores it: no `precision`, no `file`. */
const engineJsonBytes = (board: FixtureBoard) =>
  Buffer.byteLength(
    JSON.stringify({
      images: board.images.map(({ file: _file, ...image }) => image),
      strokes: board.strokes.map(({ precision: _precision, ...stroke }) => stroke),
      texts: board.texts,
      version: 1,
    })
  );

describe("codec fixtures", () => {
  it("JSON vectors are current", async () => {
    for (const [path, content] of Object.entries(await vectorFiles())) checkOrWrite(path, content);
  });

  it("encoded sample boards are current", async () => {
    const index = [];
    for (const [name, board] of Object.entries(sampleBoards())) {
      const canonical = encodeSnapshot(fixtureRecords(board));
      checkOrWrite(`codec/boards/${name}.acb`, canonical);
      await checkOrWriteDeflated(`codec/boards/${name}.deflate.acb`, canonical);
      const points = pointCount(board);
      const decoded = points <= DECODED_JSON_MAX_POINTS;
      if (decoded) checkOrWrite(`codec/boards/${name}.decoded.json`, `${JSON.stringify(plain(messageToJson(decodeMessage(canonical))))}\n`);
      index.push({
        name,
        strokes: board.strokes.length,
        texts: board.texts.length,
        images: board.images.length,
        tombstones: board.sync?.tombstones.length ?? 0,
        points,
        jsonBytes: engineJsonBytes(board),
        canonicalBytes: canonical.length,
        decoded,
      });
    }
    checkOrWrite("codec/boards/index.json", `[\n${index.map((entry) => ` ${JSON.stringify(entry)}`).join(",\n")}\n]\n`);
  });

  it("encoded sample stickers are current", async () => {
    for (const [name, sticker] of Object.entries(sampleStickers())) {
      const canonical = encodeContent(fixtureItems(sticker));
      checkOrWrite(`codec/stickers/${name}.acb`, canonical);
      await checkOrWriteDeflated(`codec/stickers/${name}.deflate.acb`, canonical);
      checkOrWrite(`codec/stickers/${name}.decoded.json`, `${JSON.stringify(plain(messageToJson(decodeMessage(canonical))))}\n`);
    }
  });
});
