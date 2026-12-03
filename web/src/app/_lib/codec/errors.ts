// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Why a message could not be read (spec/board-format.md §10), or — `model`
 * and `compressed` — why this library could not do what it was asked.
 */
export type CodecErrorCode =
  /** The first three bytes are not "ACB". */
  | "magic"
  /** A format version this codec does not read. */
  | "version"
  /** An unknown message kind, or not the kind the caller asked for. */
  | "kind"
  /** A reserved header flag is set. */
  | "flags"
  /** The declared body length is over the limit. */
  | "too-large"
  /** The input ends before a field does. */
  | "truncated"
  /** Bytes are left over after the end of the body. */
  | "trailing"
  /** The DEFLATE stream is damaged or does not give the declared length. */
  | "inflate"
  /** The body does not match its CRC-32. */
  | "checksum"
  /** A text is not well-formed UTF-8. */
  | "utf8"
  /** A field holds a value outside what the format allows. */
  | "value"
  /** Readable, but not the one canonical encoding (order, shortest form). */
  | "canonical"
  /** Encoding only: the model cannot be written (bad id, colour, number). */
  | "model"
  /** Synchronous decoding only: the message is compressed; inflate it first. */
  | "compressed";

/** The only error the codec throws. */
export class CodecError extends Error {
  readonly code: CodecErrorCode;

  constructor(code: CodecErrorCode, detail: string) {
    super(`board codec: ${code}: ${detail}`);
    this.name = "CodecError";
    this.code = code;
  }
}

export const fail = (code: CodecErrorCode, detail: string): never => {
  throw new CodecError(code, detail);
};
