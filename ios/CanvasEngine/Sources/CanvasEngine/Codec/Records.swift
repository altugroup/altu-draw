// SPDX-License-Identifier: AGPL-3.0-or-later

/// Last-writer-wins merging of what the codec carries (docs/PLAN.md §5 "How
/// data moves"): a board is a map from item id to its newest record, live or
/// tombstone. A snapshot is that whole map; a patch is a part of it; opening
/// a board is `mergeAll(snapshot, patches)`. Pure.
/// Mirrors web/src/app/_lib/codec/records.ts.

/// Item id → the newest record known for it.
public typealias RecordMap = [String: BoardRecord]

public func isTombstone(_ record: BoardRecord) -> Bool {
    if case .tombstone = record { return true }
    return false
}

/// Take records in. A record replaces what the map holds for its id only when
/// its (c, p) stamp is newer, so the result does not depend on the order
/// patches arrive in, and applying one twice changes nothing. Returns the
/// records that won.
@discardableResult
public func mergeRecords<S: Sequence>(_ map: inout RecordMap, _ incoming: S) -> [BoardRecord] where S.Element == BoardRecord {
    var won: [BoardRecord] = []
    for record in incoming {
        if let existing = map[record.id], !isNewer(c: record.c, p: record.p, thanC: existing.c, p: existing.p) { continue }
        map[record.id] = record
        won.append(record)
    }
    return won
}

public func recordsOf(_ set: RecordSet) -> [BoardRecord] {
    set.records.map(BoardRecord.live) + set.tombstones.map(BoardRecord.tombstone)
}

/// Paint order: creation clock, then creating device, then id.
public func byCreation(_ a: LiveRecord, _ b: LiveRecord) -> Bool {
    if a.oc != b.oc { return a.oc < b.oc }
    let device = utf16Compare(a.op, b.op)
    if device != 0 { return device < 0 }
    return utf16Less(a.id, b.id)
}

func byDeletion(_ a: Tombstone, _ b: Tombstone) -> Bool {
    if a.c != b.c { return a.c < b.c }
    let device = utf16Compare(a.p, b.p)
    if device != 0 { return device < 0 }
    return utf16Less(a.id, b.id)
}

/// The map as a record set in canonical order (what a snapshot holds).
public func toRecordSet(_ map: RecordMap) -> RecordSet {
    var records: [LiveRecord] = []
    var tombstones: [Tombstone] = []
    for record in map.values {
        switch record {
        case .live(let live): records.append(live)
        case .tombstone(let tombstone): tombstones.append(tombstone)
        }
    }
    return RecordSet(records: records.sorted(by: byCreation), tombstones: tombstones.sorted(by: byDeletion))
}

public func toRecordMap(_ set: RecordSet) -> RecordMap {
    var map: RecordMap = [:]
    mergeRecords(&map, recordsOf(set))
    return map
}

/// The board after a snapshot (or none) and any number of patches, in any
/// order. Tombstones are kept: a snapshot must carry them, or a device that
/// was offline could bring a deleted item back.
public func mergeAll<S: Sequence>(_ snapshot: RecordSet?, _ patches: S) -> RecordSet where S.Element == RecordSet {
    var map: RecordMap = snapshot.map(toRecordMap) ?? [:]
    for patch in patches { mergeRecords(&map, recordsOf(patch)) }
    return toRecordSet(map)
}

/// The highest clock in the set: a device's Lamport clock starts above it.
public func maxClock(_ set: RecordSet) -> Int {
    var clock = 0
    for record in set.records { clock = max(clock, record.c, record.oc) }
    for tombstone in set.tombstones { clock = max(clock, tombstone.c) }
    return clock
}

public struct ItemsContent: Equatable, Sendable {
    public var images: [CodecImage] = []
    public var strokes: [CodecStroke] = []
    public var texts: [CodecText] = []
    /// Items of a kind this version does not know (never drawn, always kept).
    public var unknown: [CodecItem] = []
    /// The board's background record, if it has one (§6.4).
    public var background: CodecBackground?
    /// Comments (§6.5): never in the engine's lists.
    public var comments: [CodecComment] = []

    public var content: BoardContent { BoardContent(images: images, strokes: strokes, texts: texts) }
    public var board: Board { Board(images: images, strokes: strokes, texts: texts, background: background) }
}

/// Items → the engine's three lists, each in the order given.
public func contentOfItems<S: Sequence>(_ items: S) -> ItemsContent where S.Element == CodecItem {
    var content = ItemsContent()
    for item in items {
        switch item {
        case .stroke(let d, _): content.strokes.append(d)
        case .text(let d, _): content.texts.append(d)
        case .image(let d, _): content.images.append(d)
        case .background(let d, _): content.background = d
        case .comment(let d, _): content.comments.append(d)
        case .unknown: content.unknown.append(item)
        }
    }
    return content
}

/// The engine's three lists → items: strokes, then texts, then images.
public func itemsOfContent(_ content: CodecContent) -> [CodecItem] {
    content.strokes.map { CodecItem.stroke($0) } + content.texts.map { CodecItem.text($0) } + content.images.map { CodecItem.image($0) }
}

/// What is on the board, each list in paint order.
public func boardOfRecords(_ set: RecordSet) -> ItemsContent {
    contentOfItems(set.records.sorted(by: byCreation).map(\.item))
}

/// Stamps for content that has none (a board from before sync metadata, a
/// new board from a template): `device` wrote every item once, strokes then
/// texts then images, with clocks `firstClock`, `firstClock + 1`, …
public func stampContent(_ content: CodecContent, _ device: String, _ firstClock: Int = 1) -> [LiveRecord] {
    itemsOfContent(content).enumerated().map { index, item in
        LiveRecord(item, c: firstClock + index, oc: firstClock + index, op: device, p: device)
    }
}
