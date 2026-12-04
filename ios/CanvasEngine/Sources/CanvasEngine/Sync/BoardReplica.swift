// SPDX-License-Identifier: AGPL-3.0-or-later

/// One device's copy of a board as last-writer-wins records
/// (spec/board-format.md §1.2, §9).
/// Mirrors web/src/app/_lib/sync/board-replica.ts.
///
/// Every item on the board (a stroke, a text box, an image) is a record keyed
/// by its id and stamped with a Lamport clock plus the device that last wrote
/// it. Two devices converge by keeping, per item, the record with the higher
/// stamp. A deleted item is a tombstone — its id and the stamp of the
/// deletion, nothing else — so a device that was offline cannot bring it back.
///
/// A record also keeps the stamp it was *created* with (`oc`/`op`): the
/// item's place in the paint order, so a stroke drawn on one device lands
/// between the same neighbours on the other.
///
/// Records of a kind this version does not know, and bytes a newer version
/// appended to an item (`extra`), are kept and written back untouched.
public final class BoardReplica {
    /// What a tombstone no longer says about the item it replaced.
    private struct Origin {
        var extra: [UInt8]?
        var oc: Int
        var op: String
    }

    public var clock: Int = 0
    /// Item id → its newest record, live or tombstone.
    public private(set) var records: [String: BoardRecord] = [:]

    public let device: String

    /// The ids of `records` in the order they were first stored: the order a
    /// JavaScript `Map` iterates in, which is the order `commit` writes
    /// tombstones (and so hands out their clocks).
    private var order: [String] = []

    /// Where items deleted during this session sat in the paint order (and
    /// their `extra` bytes), so an undo puts them back as the same item. Not
    /// stored: after a reload there is no undo history to bring one back.
    private var origins: [String: Origin] = [:]

    public init(_ device: String) {
        self.device = device
    }

    /// A replica holding `set` (a decoded snapshot, or the merged board).
    public static func restore(_ device: String, _ set: RecordSet?, _ clock: Int = 0) -> BoardReplica {
        let replica = BoardReplica(device)
        replica.clock = clock
        if let set { replica.merge(recordsOf(set)) }
        return replica
    }

    private func store(_ id: String, _ record: BoardRecord) {
        if records.updateValue(record, forKey: id) == nil { order.append(id) }
    }

    /// Everything this replica holds, in canonical order (a snapshot).
    public func toRecordSet() -> RecordSet {
        canonicalSet(records)
    }

    /// The board the records describe, each list in paint order.
    public func board() -> Board {
        boardOfRecords(toRecordSet()).board
    }

    /// Fold the local board in. Returns the records that changed, to send.
    public func commit(_ board: Board) -> [BoardRecord] {
        var changed: [BoardRecord] = []
        var seen = Set<String>()

        func fold(_ id: String, _ unchanged: (CodecItem) -> Bool, _ item: ([UInt8]?) -> CodecItem) {
            seen.insert(id)
            var live: LiveRecord?
            if case .live(let existing)? = records[id] { live = existing }
            if let live, unchanged(live.item) { return }
            clock += 1
            // A deleted item drawn again (undo) keeps its place and extra bytes.
            let origin = live.map { Origin(extra: $0.item.extra, oc: $0.oc, op: $0.op) } ?? origins[id]
            let record = LiveRecord(item(origin?.extra), c: clock, oc: origin?.oc ?? clock, op: origin?.op ?? device, p: device)
            origins[id] = nil
            store(id, .live(record))
            changed.append(.live(record))
        }

        // The order of BOARD_COLLECTIONS: strokes, texts, images.
        for element in board.strokes {
            fold(element.id, { if case .stroke(let d, _) = $0 { return d == element } else { return false } }) { .stroke(element, extra: $0) }
        }
        for element in board.texts {
            fold(element.id, { if case .text(let d, _) = $0 { return d == element } else { return false } }) { .text(element, extra: $0) }
        }
        for element in board.images {
            fold(element.id, { if case .image(let d, _) = $0 { return d == element } else { return false } }) { .image(element, extra: $0) }
        }

        // The background: written when it differs from its record. A board
        // without one is the default; undo never removes it (it is not an undo
        // step), so it is never deleted, only changed.
        var liveBackground: (record: LiveRecord, d: BoardBackground)?
        if case .live(let existing)? = records[BACKGROUND_ID], case .background(let d, _) = existing.item { liveBackground = (existing, d) }
        if board.background != nil || liveBackground != nil {
            let wanted = board.background ?? DEFAULT_BACKGROUND
            if liveBackground == nil || !sameBackground(liveBackground!.d, wanted) {
                clock += 1
                let live = liveBackground?.record
                let record = LiveRecord(
                    .background(wanted, extra: live?.item.extra), c: clock, oc: live?.oc ?? clock, op: live?.op ?? device, p: device
                )
                store(BACKGROUND_ID, .live(record))
                changed.append(.live(record))
            }
        }

        for id in order {
            // A kind this version cannot show is not on the board to begin with.
            guard case .live(let record)? = records[id], !seen.contains(id) else { continue }
            // The background is not an item on it.
            if case .unknown = record.item { continue }
            if case .background = record.item { continue }
            // Comments are not on it either (collaboration §7.6.1: never undone or erased).
            if case .comment = record.item { continue }
            origins[id] = Origin(extra: record.item.extra, oc: record.oc, op: record.op)
            clock += 1
            let tombstone = BoardRecord.tombstone(Tombstone(c: clock, id: id, p: device))
            store(id, tombstone)
            changed.append(tombstone)
        }

        return changed
    }

    /// Write a comment (collaboration §7.6.1): new, or a change of one this
    /// replica holds (its creation stamp and extra bytes kept). Comments are
    /// written here directly, never through `commit`. Returns the record.
    @discardableResult
    public func putComment(_ comment: BoardComment) -> LiveRecord {
        var live: LiveRecord?
        if case .live(let existing)? = records[comment.id], case .comment = existing.item { live = existing }
        clock += 1
        let record = LiveRecord(.comment(comment, extra: live?.item.extra), c: clock, oc: live?.oc ?? clock, op: live?.op ?? device, p: device)
        store(comment.id, .live(record))
        return record
    }

    /// Delete comments by id (a reply, or a thread's root and replies). Returns the tombstones written.
    @discardableResult
    public func deleteComments(_ ids: [String]) -> [Tombstone] {
        var out: [Tombstone] = []
        for id in ids {
            guard case .live(let existing)? = records[id], case .comment = existing.item else { continue }
            clock += 1
            let tombstone = Tombstone(c: clock, id: id, p: device)
            store(id, .tombstone(tombstone))
            out.append(tombstone)
        }
        return out
    }

    /// Take in records from the server. Returns the ones that won and must be
    /// applied to the board.
    @discardableResult
    public func merge<S: Sequence>(_ incoming: S) -> [BoardRecord] where S.Element == BoardRecord {
        var won: [BoardRecord] = []
        for record in incoming {
            var seenClock = record.c
            if case .live(let live) = record { seenClock = max(seenClock, live.oc) }
            clock = max(clock, seenClock)
            let existing = records[record.id]
            if let existing, !isNewer(c: record.c, p: record.p, thanC: existing.c, p: existing.p) { continue }
            if case .live(let live)? = existing, isTombstone(record) {
                if case .unknown = live.item {} else {
                    origins[record.id] = Origin(extra: live.item.extra, oc: live.oc, op: live.op)
                }
            }
            store(record.id, record)
            won.append(record)
        }
        return won
    }

    /// Apply won records to a board: a winning item replaces the one with its
    /// id or, if the board lacks it, goes in by creation order; a tombstone
    /// removes it. Only the records' items are touched.
    ///
    /// The engine calls this with `current = true` for the live board and for
    /// every undo step alike (`BoardEngine.applyRemote`, `History.fold`): the
    /// items then match in every step, which takes them out of every step's
    /// change set (spec/collaboration.md §5.3), so undo and redo never revert
    /// or remove another device's work nor bring back what it deleted.
    /// `current = false` also leaves out items this device created that the
    /// board lacks; nothing in the app uses it any more.
    public func applyTo(_ board: Board, _ won: [BoardRecord], _ current: Bool) -> Board {
        if won.isEmpty { return board }
        var next = board

        /// Replace the item with the record's id, or insert the record's item
        /// before the first item created after it.
        func place<Item>(_ list: inout [Item], _ record: LiveRecord, _ item: Item, _ id: (Item) -> String) {
            if let index = list.firstIndex(where: { id($0) == record.id }) {
                list[index] = item
                return
            }
            if !current && record.op == device { return }
            let at = list.firstIndex { element in
                if case .live(let other)? = records[id(element)] { return byCreation(record, other) }
                return false
            }
            if let at { list.insert(item, at: at) } else { list.append(item) }
        }

        for record in won {
            if record.id == BACKGROUND_ID {
                // The background is the same in every undo step: it is not one.
                if case .live(let live) = record, case .background(let d, _) = live.item { next.background = d } else { next.background = nil }
                continue
            }
            switch record {
            case .tombstone(let tombstone):
                // A tombstone names only the id: look in every list.
                if let index = next.strokes.firstIndex(where: { $0.id == tombstone.id }) { next.strokes.remove(at: index) }
                if let index = next.texts.firstIndex(where: { $0.id == tombstone.id }) { next.texts.remove(at: index) }
                if let index = next.images.firstIndex(where: { $0.id == tombstone.id }) { next.images.remove(at: index) }
            case .live(let live):
                switch live.item {
                case .unknown, .background, .comment: continue
                case .stroke(let d, _): place(&next.strokes, live, d) { $0.id }
                case .text(let d, _): place(&next.texts, live, d) { $0.id }
                case .image(let d, _): place(&next.images, live, d) { $0.id }
                }
            }
        }

        return next
    }
}

/// The free `toRecordSet` (Codec/Records.swift), which the method of the same
/// name hides inside the class.
private func canonicalSet(_ map: RecordMap) -> RecordSet { toRecordSet(map) }
