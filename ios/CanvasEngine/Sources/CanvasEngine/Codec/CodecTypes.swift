// SPDX-License-Identifier: AGPL-3.0-or-later

/// The model the codec reads and writes (spec/board-format.md §1).
/// Mirrors web/src/app/_lib/codec/types.ts.
///
/// Items are the engine's own (`Board/Types.swift`): `CodecStroke` is
/// `Stroke` (which carries `precision`), `CodecText` is `TextBox`, and
/// `CodecImage` is `BoardImage` with its `file` set.

public typealias CodecStroke = Stroke
public typealias CodecText = TextBox
public typealias CodecImage = BoardImage
/// The board's background (§6.4): one per board, always with `BACKGROUND_ID`.
public typealias CodecBackground = BoardBackground
/// A comment (§6.5): never in the engine's lists (collaboration §7.6.1).
public typealias CodecComment = BoardComment

/// One item, tagged with its kind. `extra` is bytes a newer version of the
/// format appended to the item; keep it when the item changes. An `unknown`
/// item is a kind this version cannot read, kept as it arrived.
public enum CodecItem: Equatable, Sendable {
    case stroke(CodecStroke, extra: [UInt8]? = nil)
    case text(CodecText, extra: [UInt8]? = nil)
    case image(CodecImage, extra: [UInt8]? = nil)
    case background(CodecBackground, extra: [UInt8]? = nil)
    case comment(CodecComment, extra: [UInt8]? = nil)
    case unknown(id: String, kind: Int, raw: [UInt8])

    public var id: String {
        switch self {
        case .stroke(let d, _): return d.id
        case .text(let d, _): return d.id
        case .image(let d, _): return d.id
        case .background: return BACKGROUND_ID
        case .comment(let d, _): return d.id
        case .unknown(let id, _, _): return id
        }
    }

    public var extra: [UInt8]? {
        switch self {
        case .stroke(_, let extra), .text(_, let extra), .image(_, let extra), .background(_, let extra), .comment(_, let extra): return extra
        case .unknown: return nil
        }
    }

    /// "stroke", "text", "image", "background", "comment" or "unknown" (`k` in the TypeScript model).
    public var k: String {
        switch self {
        case .stroke: return "stroke"
        case .text: return "text"
        case .image: return "image"
        case .background: return "background"
        case .comment: return "comment"
        case .unknown: return "unknown"
        }
    }
}

/// An item on the board with its last-writer-wins stamps.
public struct LiveRecord: Equatable, Sendable {
    public var item: CodecItem
    /// Clock of the last write.
    public var c: Int
    /// Creation clock: with `op`, the item's place in the paint order.
    public var oc: Int
    /// Device that created the item (16 hex characters).
    public var op: String
    /// Device of the last write.
    public var p: String

    public init(_ item: CodecItem, c: Int, oc: Int, op: String, p: String) {
        self.item = item
        self.c = c
        self.oc = oc
        self.op = op
        self.p = p
    }

    public var id: String { item.id }
}

/// A deleted item: only the stamp of the deletion is kept.
public struct Tombstone: Equatable, Sendable {
    public var c: Int
    public var id: String
    public var p: String

    public init(c: Int, id: String, p: String) {
        self.c = c
        self.id = id
        self.p = p
    }
}

public enum BoardRecord: Equatable, Sendable {
    case live(LiveRecord)
    case tombstone(Tombstone)

    public var id: String {
        switch self {
        case .live(let record): return record.id
        case .tombstone(let tombstone): return tombstone.id
        }
    }

    public var c: Int {
        switch self {
        case .live(let record): return record.c
        case .tombstone(let tombstone): return tombstone.c
        }
    }

    public var p: String {
        switch self {
        case .live(let record): return record.p
        case .tombstone(let tombstone): return tombstone.p
        }
    }
}

/// The payload of a snapshot (the whole board) or a patch (what one save
/// changed). Any order going in; canonical order coming out of the decoder:
/// records by (oc, op, id), tombstones by (c, p, id).
public struct RecordSet: Equatable, Sendable {
    public var records: [LiveRecord]
    public var tombstones: [Tombstone]

    public init(records: [LiveRecord] = [], tombstones: [Tombstone] = []) {
        self.records = records
        self.tombstones = tombstones
    }
}

public enum MessageKind: String, Equatable, Sendable, CaseIterable {
    case snapshot, patch, content
}

public enum DecodedMessage: Equatable, Sendable {
    case snapshot(RecordSet)
    case patch(RecordSet)
    case content([CodecItem])

    public var kind: MessageKind {
        switch self {
        case .snapshot: return .snapshot
        case .patch: return .patch
        case .content: return .content
        }
    }
}

/// A sticker's or clipboard copy's content in the engine's three lists.
public typealias CodecContent = BoardContent
