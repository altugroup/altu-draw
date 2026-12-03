// SPDX-License-Identifier: AGPL-3.0-or-later

import Compression

/// The DEFLATE form of a message (spec/board-format.md §7.2): same header
/// with flag bit 0 set, and the body as a raw DEFLATE stream.
/// Mirrors web/src/app/_lib/codec/compress.ts; synchronous here, because
/// Apple's Compression framework is (`COMPRESSION_ZLIB` is raw DEFLATE).

private let CHUNK = 64 * 1024

/// Run a compression stream over `input`. Returns nil when the stream is
/// invalid, ends early, is followed by more input, or gives more than
/// `limit` bytes. Output grows in chunks, so a lying header cannot make this
/// allocate more than the data really inflates to.
///
/// Apple's decoder reads ahead: given a stream followed by a stray byte it
/// reports the end with all input "consumed". So when decoding, the last
/// input byte is held back first: a stream that has already ended without
/// it is followed by bytes that are not part of it. (A complete DEFLATE
/// stream always needs its last byte: the final block ends inside it.)
private func pipe(_ input: [UInt8], _ operation: compression_stream_operation, limit: Int) -> [UInt8]? {
    let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    defer { streamPointer.deallocate() }
    guard compression_stream_init(streamPointer, operation, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
    defer { compression_stream_destroy(streamPointer) }

    var output: [UInt8] = []
    let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: CHUNK)
    defer { chunk.deallocate() }
    let decoding = operation == COMPRESSION_STREAM_DECODE
    if decoding && input.isEmpty { return nil }

    return input.withUnsafeBufferPointer { source -> [UInt8]? in
        // An empty array may have no base address; the stream needs one.
        let empty = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { empty.deallocate() }
        streamPointer.pointee.src_ptr = source.baseAddress ?? UnsafePointer(empty)
        var heldBack = decoding ? 1 : 0
        streamPointer.pointee.src_size = source.count - heldBack
        while true {
            streamPointer.pointee.dst_ptr = chunk
            streamPointer.pointee.dst_size = CHUNK
            let finalize = heldBack == 0
            let status = compression_stream_process(streamPointer, finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let produced = CHUNK - streamPointer.pointee.dst_size
            if produced > 0 {
                if output.count + produced > limit { return nil }
                output.append(contentsOf: UnsafeBufferPointer(start: chunk, count: produced))
            }
            switch status {
            case COMPRESSION_STATUS_OK:
                if !finalize {
                    // Everything but the last byte is in and the output is drained: hand over the last byte.
                    if streamPointer.pointee.src_size == 0 && streamPointer.pointee.dst_size > 0 {
                        heldBack = 0
                        streamPointer.pointee.src_size = 1
                    }
                    continue
                }
                // No progress with input exhausted: the stream ended early.
                if produced == 0 && streamPointer.pointee.src_size == 0 { return nil }
                continue
            case COMPRESSION_STATUS_END:
                // The whole input must have been the stream.
                return heldBack == 0 && streamPointer.pointee.src_size == 0 ? output : nil
            default:
                return nil
            }
        }
    }
}

/// Raw DEFLATE of `data` (RFC 1951, no wrapper).
public func deflateRaw(_ data: [UInt8]) -> [UInt8]? {
    pipe(data, COMPRESSION_STREAM_ENCODE, limit: Int.max)
}

/// Inflate a raw DEFLATE stream that must be exactly the whole input and give
/// at most `limit` bytes.
public func inflateRaw(_ data: [UInt8], limit: Int) -> [UInt8]? {
    pipe(data, COMPRESSION_STREAM_DECODE, limit: limit)
}

/// The compressed form of a canonical message, or the message itself when
/// DEFLATE would not make it smaller (tiny patches).
public func deflateMessage(_ message: [UInt8]) throws -> [UInt8] {
    let header = try readHeader(message)
    if header.compressed { return message }
    let body = Array(message[header.bodyOffset...])
    guard let deflated = deflateRaw(body), deflated.count < body.count else { return message }
    return try frame(header.kind, header.bodyLength, header.crc, deflated, true)
}

/// The canonical form of a message in either form.
public func inflateMessage(_ message: [UInt8]) throws -> [UInt8] {
    let header = try readHeader(message)
    if !header.compressed { return message }
    guard let body = inflateRaw(Array(message[header.bodyOffset...]), limit: header.bodyLength) else {
        throw fail(.inflate, "the DEFLATE stream is damaged or too long")
    }
    if body.count != header.bodyLength { throw fail(.inflate, "inflated body is shorter than its declared length") }
    return try frame(header.kind, header.bodyLength, header.crc, body, false)
}

/// Decode a message in either form.
public func unpack(_ message: [UInt8]) throws -> DecodedMessage { try decodeMessage(try inflateMessage(message)) }

/// `boards.snapshot` bytes → records.
public func unpackSnapshot(_ message: [UInt8]) throws -> RecordSet { try decodeSnapshot(try inflateMessage(message)) }
/// `board_patches.body` bytes → records.
public func unpackPatch(_ message: [UInt8]) throws -> RecordSet { try decodePatch(try inflateMessage(message)) }
/// `stickers.body` bytes → items.
public func unpackContent(_ message: [UInt8]) throws -> [CodecItem] { try decodeContent(try inflateMessage(message)) }

/// Records → `boards.snapshot` bytes (compressed).
public func packSnapshot(_ records: RecordSet) throws -> [UInt8] { try deflateMessage(try encodeSnapshot(records)) }
/// Records → `board_patches.body` bytes (compressed when that is smaller).
public func packPatch(_ records: RecordSet) throws -> [UInt8] { try deflateMessage(try encodePatch(records)) }
/// Items → `stickers.body` bytes.
public func packContent(_ items: [CodecItem]) throws -> [UInt8] { try deflateMessage(try encodeContent(items)) }
