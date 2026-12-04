// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The board codec: the binary format of spec/board-format.md.
 *
 * - `encodeSnapshot` / `encodePatch` / `encodeContent` and `decode*` are
 *   synchronous and work on the canonical (uncompressed) form.
 * - `pack*` / `unpack*` add raw DEFLATE and are what goes into and comes out
 *   of `boards.snapshot`, `board_patches.body` and `stickers.body`.
 * - `mergeAll` folds a snapshot and patches into the board, last writer wins.
 *
 * No dependencies; runs in browsers and Node 20+.
 */

export { bytesEqual, fromHex, toHex } from "./bytes";
export { canonicalColor, FORMAT_PALETTE, parseColor } from "./colors";
export {
  deflateMessage,
  inflateMessage,
  packContent,
  packPatch,
  packSnapshot,
  unpack,
  unpackContent,
  unpackPatch,
  unpackSnapshot,
} from "./compress";
export { crc32 } from "./crc32";
export { CodecError, type CodecErrorCode } from "./errors";
export { idFromLegacy, isId, randomId } from "./ids";
export { quantizeOpacity, strokePrecision } from "./items";
export {
  decodeContent,
  decodeMessage,
  decodePatch,
  decodeSnapshot,
  encodeContent,
  encodePatch,
  encodeSnapshot,
  FORMAT_VERSION,
  MAX_BODY_LENGTH,
  readHeader,
  type MessageHeader,
} from "./message";
export {
  DEFAULT_PRECISION,
  dequantize,
  inferPrecision,
  MAX_PRECISION,
  MIN_PRECISION,
  precisionForZoom,
  quantize,
} from "./quantize";
export {
  boardOfRecords,
  byCreation,
  contentOfItems,
  isTombstone,
  itemsOfContent,
  maxClock,
  mergeAll,
  mergeRecords,
  recordsOf,
  stampContent,
  toRecordMap,
  toRecordSet,
  type RecordMap,
} from "./records";
export type {
  BoardRecord,
  CodecBackground,
  CodecContent,
  CodecImage,
  CodecItem,
  CodecStroke,
  CodecText,
  DecodedMessage,
  FileRef,
  LiveRecord,
  MessageKind,
  RecordSet,
  RecordStamps,
  Tombstone,
} from "./types";
