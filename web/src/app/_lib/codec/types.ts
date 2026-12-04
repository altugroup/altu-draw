// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BoardBackground } from "../board/background";
import type { BoardComment } from "../board/comments";
import type { BoardImage, FileRef, Stroke, TextBox } from "../board/types";

/**
 * The model the codec reads and writes (spec/board-format.md §1).
 *
 * Items are the engine's own (`../board/types`). Ids are 8 bytes, written
 * as 16 lower-case hex characters; an image names its file by hash.
 */

/** The engine's stroke: `precision` is the grid it is stored on (§4). */
export type CodecStroke = Stroke;

export type CodecText = TextBox;

export type { FileRef };

export type CodecImage = BoardImage;

/** The board's background (§6.4): one per board, always with `BACKGROUND_ID`. */
export type CodecBackground = BoardBackground;

/**
 * One item, tagged with its kind. `extra` is bytes a newer version of the
 * format appended to the item; keep it when the item changes. An `unknown`
 * item is a kind this version cannot read, kept as it arrived.
 */
export type CodecItem =
  | { d: CodecStroke; extra?: Uint8Array; id: string; k: "stroke" }
  | { d: CodecText; extra?: Uint8Array; id: string; k: "text" }
  | { d: CodecImage; extra?: Uint8Array; id: string; k: "image" }
  | { d: CodecBackground; extra?: Uint8Array; id: string; k: "background" }
  | { d: CodecComment; extra?: Uint8Array; id: string; k: "comment" }
  | { id: string; k: "unknown"; kind: number; raw: Uint8Array };

/** A comment (§6.5): a pin's root or a reply. */
export type CodecComment = BoardComment;

/** Last-writer-wins stamps (`../sync/lww`): Lamport clock + device id. */
export type RecordStamps = {
  /** Clock of the last write. */
  c: number;
  /** Creation clock: with `op`, the item's place in the paint order. */
  oc: number;
  /** Device that created the item (16 hex characters). */
  op: string;
  /** Device of the last write. */
  p: string;
};

/** An item on the board with its stamps. */
export type LiveRecord = CodecItem & RecordStamps;

/** A deleted item: only the stamp of the deletion is kept. */
export type Tombstone = { c: number; id: string; p: string; x: 1 };

export type BoardRecord = LiveRecord | Tombstone;

/**
 * The payload of a snapshot (the whole board) or a patch (what one save
 * changed). Any order going in; canonical order coming out of the decoder:
 * records by (oc, op, id), tombstones by (c, p, id).
 */
export type RecordSet = { records: LiveRecord[]; tombstones: Tombstone[] };

export type MessageKind = "snapshot" | "patch" | "content";

export type DecodedMessage =
  | ({ kind: "snapshot" | "patch" } & RecordSet)
  | { items: CodecItem[]; kind: "content" };

/** A sticker's or clipboard copy's content in the engine's three lists. */
export type CodecContent = {
  images: CodecImage[];
  strokes: CodecStroke[];
  texts: CodecText[];
};
