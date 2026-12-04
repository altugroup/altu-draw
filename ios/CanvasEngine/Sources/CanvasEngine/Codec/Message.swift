// SPDX-License-Identifier: AGPL-3.0-or-later

/// Messages (spec/board-format.md §7–§9): a small header, then the body.
///
///   "ACB"  version  kind  flags  bodyLength(varint)  crc32(u32 LE)  body
///
/// Everything here works on the *canonical* form: flags = 0, the body stored
/// as it is. That form is what "byte for byte" means across platforms.
/// `Compress.swift` turns it into the DEFLATE form for storage and back.
/// Mirrors web/src/app/_lib/codec/message.ts.

public let FORMAT_VERSION: UInt8 = 1
public let FLAG_DEFLATE: UInt8 = 0x01
/// Largest body, uncompressed: 256 MiB.
public let MAX_BODY_LENGTH = 268_435_456

private let MAGIC: [UInt8] = [0x41, 0x43, 0x42] // "ACB"

private func kindCode(_ kind: MessageKind) -> UInt8 {
    switch kind {
    case .snapshot: return 1
    case .patch: return 2
    case .content: return 3
    }
}

private let KIND_NAMES: [MessageKind?] = [nil, .snapshot, .patch, .content]

/// Smallest encodings, used to reject absurd counts before allocating.
private let MIN_RECORD_BYTES = 14
private let MIN_TOMBSTONE_BYTES = 10
private let MIN_CONTENT_ITEM_BYTES = 10

public struct MessageHeader: Equatable, Sendable {
    /// Offset of the first body byte.
    public var bodyOffset: Int
    /// Length of the body once inflated.
    public var bodyLength: Int
    public var compressed: Bool
    public var crc: UInt32
    public var kind: MessageKind
}

/// Read and check the header (spec §7). The body is not looked at.
public func readHeader(_ message: [UInt8]) throws -> MessageHeader {
    if message.count < 3 || message[0] != MAGIC[0] || message[1] != MAGIC[1] || message[2] != MAGIC[2] {
        throw fail(.magic, "not a board message")
    }
    var reader = Reader(message, start: 3)
    let version = try reader.u8()
    if version != FORMAT_VERSION { throw fail(.version, "format version \(version)") }
    let kindByte = Int(try reader.u8())
    guard kindByte < KIND_NAMES.count, let kind = KIND_NAMES[kindByte] else { throw fail(.kind, "unknown message kind") }
    let flags = try reader.u8()
    if flags & ~FLAG_DEFLATE != 0 { throw fail(.flags, "reserved header flag set") }
    let bodyLength = try reader.varint()
    if bodyLength > UInt64(MAX_BODY_LENGTH) { throw fail(.tooLarge, "body of \(bodyLength) bytes") }
    let crc = try reader.u32()
    return MessageHeader(bodyOffset: reader.pos, bodyLength: Int(bodyLength), compressed: flags == FLAG_DEFLATE, crc: crc, kind: kind)
}

/// A message around `data`: the body itself, or its DEFLATE stream.
public func frame<S: Sequence>(_ kind: MessageKind, _ bodyLength: Int, _ crc: UInt32, _ data: S, _ compressed: Bool) throws -> [UInt8]
where S.Element == UInt8 {
    var writer = Writer()
    writer.bytes(MAGIC)
    writer.u8(FORMAT_VERSION)
    writer.u8(kindCode(kind))
    writer.u8(compressed ? FLAG_DEFLATE : 0)
    try writer.varint(bodyLength)
    writer.u32(crc)
    writer.bytes(data)
    return writer.finish()
}

private func canonical(_ kind: MessageKind, _ body: [UInt8]) throws -> [UInt8] {
    try frame(kind, body.count, crc32(body), body, false)
}

// ── Encoding ────────────────────────────────────────────────────────────

private func checkClock(_ value: Int, _ what: String) throws {
    if value < 0 || UInt64(value) > MAX_VARINT { throw fail(.model, "\(what) must be an integer 0 … 2^53 - 1: \(value)") }
}

private func encodeRecordSet(_ kind: MessageKind, _ set: RecordSet) throws -> [UInt8] {
    var ids = Set<String>()
    var devices = Set<String>()
    func note(_ id: String) throws {
        _ = try idBytes(id)
        if !ids.insert(id).inserted { throw fail(.model, "id \(id) appears twice") }
    }
    for record in set.records {
        try note(record.id)
        try checkClock(record.oc, "oc")
        try checkClock(record.c, "c")
        if record.c < record.oc { throw fail(.model, "record \(record.id) was written (c) before it was created (oc)") }
        _ = try idBytes(record.op)
        _ = try idBytes(record.p)
        devices.insert(record.op)
        devices.insert(record.p)
    }
    for tombstone in set.tombstones {
        try note(tombstone.id)
        try checkClock(tombstone.c, "c")
        _ = try idBytes(tombstone.p)
        devices.insert(tombstone.p)
    }

    let table = devices.sorted(by: utf16Less)
    var index: [String: Int] = [:]
    for (i, device) in table.enumerated() { index[device] = i }
    let records = set.records.sorted(by: byCreation)
    let tombstones = set.tombstones.sorted(by: byDeletion)

    var writer = Writer()
    try writer.varint(table.count)
    for device in table { writer.bytes(try idBytes(device)) }

    try writer.varint(records.count)
    var clock = 0
    for record in records {
        writer.bytes(try idBytes(record.id))
        try writer.varint(record.oc - clock)
        try writer.varint(index[record.op]!)
        try writer.varint(record.c - record.oc)
        try writer.varint(index[record.p]!)
        try writeItem(&writer, record.item)
        clock = record.oc
    }

    try writer.varint(tombstones.count)
    clock = 0
    for tombstone in tombstones {
        try writer.varint(tombstone.c - clock)
        try writer.varint(index[tombstone.p]!)
        writer.bytes(try idBytes(tombstone.id))
        clock = tombstone.c
    }
    return try canonical(kind, writer.finish())
}

/// The whole board (`boards.snapshot`), canonical form.
public func encodeSnapshot(_ set: RecordSet) throws -> [UInt8] { try encodeRecordSet(.snapshot, set) }

/// What one save changed (`board_patches.body`), canonical form.
public func encodePatch(_ set: RecordSet) throws -> [UInt8] { try encodeRecordSet(.patch, set) }

/// Items without stamps, in the order given (`stickers.body`), canonical form.
public func encodeContent(_ items: [CodecItem]) throws -> [UInt8] {
    var ids = Set<String>()
    var writer = Writer()
    try writer.varint(items.count)
    for item in items {
        if !ids.insert(item.id).inserted { throw fail(.model, "id \(item.id) appears twice") }
        if case .background = item { throw fail(.model, "content cannot hold a background") }
        if case .comment = item { throw fail(.model, "content cannot hold a comment") }
        writer.bytes(try idBytes(item.id))
        try writeItem(&writer, item)
    }
    return try canonical(.content, writer.finish())
}

/// Encode a decoded message again (canonical form).
public func encodeMessage(_ message: DecodedMessage) throws -> [UInt8] {
    switch message {
    case .snapshot(let set): return try encodeSnapshot(set)
    case .patch(let set): return try encodePatch(set)
    case .content(let items): return try encodeContent(items)
    }
}

// ── Decoding ────────────────────────────────────────────────────────────

private func readId(_ reader: inout Reader) throws -> String { toHex(try reader.bytes(8)) }

private func readCount(_ reader: inout Reader, _ minBytes: Int) throws -> Int {
    let count = try reader.varint()
    // count ≤ 2^53 − 1 and minBytes ≤ 14: the product fits a UInt64.
    if count * UInt64(minBytes) > UInt64(reader.remaining) { throw fail(.truncated, "count runs past the body") }
    return Int(count)
}

private func addClock(_ base: Int, _ delta: UInt64) throws -> Int {
    // Both are at most 2^53 − 1: the sum fits.
    let sum = UInt64(base) + delta
    if sum > MAX_VARINT { throw fail(.value, "clock over 2^53 - 1") }
    return Int(sum)
}

private func decodeRecordSet(_ reader: inout Reader) throws -> RecordSet {
    let deviceCount = try readCount(&reader, 8)
    var devices: [String] = []
    devices.reserveCapacity(deviceCount)
    for i in 0..<deviceCount {
        let device = try readId(&reader)
        if i > 0 && !utf16Less(devices[i - 1], device) { throw fail(.canonical, "device table is not strictly ascending") }
        devices.append(device)
    }
    var used = [Bool](repeating: false, count: deviceCount)
    func readDevice(_ reader: inout Reader) throws -> Int {
        let index = try reader.varint()
        if index >= UInt64(deviceCount) { throw fail(.value, "device index outside the table") }
        used[Int(index)] = true
        return Int(index)
    }
    var ids = Set<String>()
    func note(_ id: String) throws {
        if !ids.insert(id).inserted { throw fail(.value, "id \(id) appears twice") }
    }

    let recordCount = try readCount(&reader, MIN_RECORD_BYTES)
    var records: [LiveRecord] = []
    records.reserveCapacity(recordCount)
    var oc = 0
    var lastDevice = -1
    var lastId = ""
    for i in 0..<recordCount {
        let id = try readId(&reader)
        let step = try reader.varint()
        oc = try addClock(oc, step)
        let op = try readDevice(&reader)
        let c = try addClock(oc, reader.varint())
        let p = try readDevice(&reader)
        if i > 0 && step == 0 && (op < lastDevice || (op == lastDevice && !utf16Less(lastId, id))) {
            throw fail(.canonical, "records are not in (oc, op, id) order")
        }
        let item = try readItem(&reader, id)
        try note(id)
        records.append(LiveRecord(item, c: c, oc: oc, op: devices[op], p: devices[p]))
        lastDevice = op
        lastId = id
    }

    let tombstoneCount = try readCount(&reader, MIN_TOMBSTONE_BYTES)
    var tombstones: [Tombstone] = []
    tombstones.reserveCapacity(tombstoneCount)
    var c = 0
    lastDevice = -1
    lastId = ""
    for i in 0..<tombstoneCount {
        let step = try reader.varint()
        c = try addClock(c, step)
        let p = try readDevice(&reader)
        let id = try readId(&reader)
        if i > 0 && step == 0 && (p < lastDevice || (p == lastDevice && !utf16Less(lastId, id))) {
            throw fail(.canonical, "tombstones are not in (c, p, id) order")
        }
        try note(id)
        tombstones.append(Tombstone(c: c, id: id, p: devices[p]))
        lastDevice = p
        lastId = id
    }

    if reader.remaining > 0 { throw fail(.trailing, "bytes after the tombstones") }
    if used.contains(false) { throw fail(.canonical, "device table has an unused entry") }
    return RecordSet(records: records, tombstones: tombstones)
}

private func decodeContentBody(_ reader: inout Reader) throws -> [CodecItem] {
    let count = try readCount(&reader, MIN_CONTENT_ITEM_BYTES)
    var ids = Set<String>()
    var items: [CodecItem] = []
    items.reserveCapacity(count)
    for _ in 0..<count {
        let id = try readId(&reader)
        let item = try readItem(&reader, id)
        if case .background = item { throw fail(.value, "content cannot hold a background") }
        if case .comment = item { throw fail(.value, "content cannot hold a comment") }
        if !ids.insert(id).inserted { throw fail(.value, "id \(id) appears twice") }
        items.append(item)
    }
    if reader.remaining > 0 { throw fail(.trailing, "bytes after the items") }
    return items
}

/// Decode a message in canonical (stored) form. A compressed message throws
/// `compressed`: pass it through `inflateMessage` first, or use `unpack`.
public func decodeMessage(_ message: [UInt8]) throws -> DecodedMessage {
    let header = try readHeader(message)
    if header.compressed { throw fail(.compressed, "inflate the message first") }
    let stored = message.count - header.bodyOffset
    if stored < header.bodyLength { throw fail(.truncated, "body is shorter than its declared length") }
    if stored > header.bodyLength { throw fail(.trailing, "bytes after the body") }
    if crc32(message, start: header.bodyOffset) != header.crc { throw fail(.checksum, "body does not match its CRC-32") }
    var reader = Reader(message, start: header.bodyOffset)
    switch header.kind {
    case .content: return .content(try decodeContentBody(&reader))
    case .snapshot: return .snapshot(try decodeRecordSet(&reader))
    case .patch: return .patch(try decodeRecordSet(&reader))
    }
}

public func decodeSnapshot(_ message: [UInt8]) throws -> RecordSet {
    let decoded = try decodeMessage(message)
    guard case .snapshot(let set) = decoded else { throw fail(.kind, "expected a snapshot, got a \(decoded.kind.rawValue)") }
    return set
}

public func decodePatch(_ message: [UInt8]) throws -> RecordSet {
    let decoded = try decodeMessage(message)
    guard case .patch(let set) = decoded else { throw fail(.kind, "expected a patch, got a \(decoded.kind.rawValue)") }
    return set
}

public func decodeContent(_ message: [UInt8]) throws -> [CodecItem] {
    let decoded = try decodeMessage(message)
    guard case .content(let items) = decoded else { throw fail(.kind, "expected a content, got a \(decoded.kind.rawValue)") }
    return items
}
