// SPDX-License-Identifier: AGPL-3.0-or-later

import { BACKGROUND_ID } from "../../app/_lib/board/background";
import { stampContent } from "../../app/_lib/codec";
import type { CodecItem, LiveRecord, RecordSet } from "../../app/_lib/codec";
import { FIXTURE_DEVICE, type FixtureBoard, type FixtureSticker } from "./types";

/**
 * A sample board as the records a snapshot holds (fixtures/README.md):
 * its `sync` stamps when it has them, otherwise FIXTURE_DEVICE wrote every
 * item once, strokes then texts then images, clocks 1, 2, 3 …, and then
 * its background, if it has one, with the next clock.
 */
export function fixtureRecords(board: FixtureBoard): RecordSet {
  const content = {
    images: board.images.map(({ file, height, id, layer, order, width, x, y }) => ({ file, height, id, layer, order, width, x, y })),
    strokes: board.strokes,
    texts: board.texts,
  };
  const records = stampContent(content, FIXTURE_DEVICE);
  if (board.background) {
    const clock = records.length + 1;
    records.push({ c: clock, d: board.background, id: BACKGROUND_ID, k: "background", oc: clock, op: FIXTURE_DEVICE, p: FIXTURE_DEVICE });
  }
  if (!board.sync) return { records, tombstones: [] };
  const stamps = new Map(board.sync.records.map((stamp) => [stamp.id, stamp]));
  return {
    records: records.map((record): LiveRecord => {
      const stamp = stamps.get(record.id);
      if (!stamp) throw new Error(`fixture item ${record.id} has no stamp`);
      return { ...record, c: stamp.c, oc: stamp.oc, op: stamp.op, p: stamp.p };
    }),
    tombstones: board.sync.tombstones.map((tombstone) => ({ ...tombstone, x: 1 as const })),
  };
}

/** A sample sticker's content as the items `stickers.body` holds. */
export function fixtureItems(sticker: FixtureSticker): CodecItem[] {
  return [
    ...sticker.strokes.map((d): CodecItem => ({ d, id: d.id, k: "stroke" })),
    ...sticker.texts.map((d): CodecItem => ({ d, id: d.id, k: "text" })),
    ...sticker.images.map(({ file, height, id, layer, order, width, x, y }): CodecItem => ({
      d: { file, height, id, layer, order, width, x, y },
      id,
      k: "image",
    })),
  ];
}
