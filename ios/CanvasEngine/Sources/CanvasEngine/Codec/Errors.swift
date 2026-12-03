// SPDX-License-Identifier: AGPL-3.0-or-later

/// Why a message could not be read (spec/board-format.md §10), or — `model`
/// and `compressed` — why this library could not do what it was asked.
/// Mirrors web/src/app/_lib/codec/errors.ts.
public enum CodecErrorCode: String, Sendable, CaseIterable {
    /// The first three bytes are not "ACB".
    case magic
    /// A format version this codec does not read.
    case version
    /// An unknown message kind, or not the kind the caller asked for.
    case kind
    /// A reserved header flag is set.
    case flags
    /// The declared body length is over the limit.
    case tooLarge = "too-large"
    /// The input ends before a field does.
    case truncated
    /// Bytes are left over after the end of the body.
    case trailing
    /// The DEFLATE stream is damaged or does not give the declared length.
    case inflate
    /// The body does not match its CRC-32.
    case checksum
    /// A text is not well-formed UTF-8.
    case utf8
    /// A field holds a value outside what the format allows.
    case value
    /// Readable, but not the one canonical encoding (order, shortest form).
    case canonical
    /// Encoding only: the model cannot be written (bad id, colour, number).
    case model
    /// `decodeMessage` only: the message is compressed; inflate it first.
    case compressed
}

/// The only error the codec throws.
public struct CodecError: Error, Equatable, CustomStringConvertible {
    public let code: CodecErrorCode
    public let detail: String

    public init(_ code: CodecErrorCode, _ detail: String) {
        self.code = code
        self.detail = detail
    }

    public var description: String { "board codec: \(code.rawValue): \(detail)" }
}

@inline(__always)
func fail(_ code: CodecErrorCode, _ detail: @autoclosure () -> String) -> CodecError {
    CodecError(code, detail())
}
