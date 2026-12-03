// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import Foundation

/// The account's stickers: rows of the `stickers` table (supabase/README.md),
/// kept on the device and changed through the outbox.
/// Mirrors web/src/app/_lib/store/stickers.ts.
///
/// A row is replaced as a whole. `body` is the sticker's content in the
/// binary board format; `file_hashes` lists its image files, so file cleanup
/// keeps them. Deleting is a soft delete.

func stickerOf(_ row: StickerRow) -> Sticker? {
    guard let items = try? unpackContent([UInt8](row.body)) else {
        NSLog("Altu Draw: a sticker could not be read: \(row.id)")
        return nil
    }
    let content = contentOfItems(items)
    return Sticker(
        createdAt: parseTime(row.created_at), height: row.height, id: row.id, images: content.images, number: row.number,
        strokes: content.strokes, texts: content.texts, width: row.width
    )
}

public func rowOfSticker(_ sticker: Sticker, deleted: Bool = false) throws -> StickerRow {
    StickerRow(
        body: Data(try packContent(itemsOfContent(sticker.content))), created_at: isoString(sticker.createdAt > 0 ? sticker.createdAt : nowMs()),
        deleted: deleted, file_hashes: Array(Set(sticker.images.map(\.file.hash))).sorted(), height: sticker.height, id: sticker.id,
        number: sticker.number, updated_at: isoString(), width: sticker.width
    )
}

@MainActor
public final class StickerStore {
    private var rows: [String: StickerRow] = [:]
    private var stickers: [Sticker] = []
    private var listeners: [Int: () -> Void] = [:]
    private var nextListener = 0
    private var refreshing: Task<Void, Error>?
    /// The last local write (tests wait on it).
    public private(set) var lastCommit: Task<Void, Never>?

    private let db: DbQueue
    private let remote: Remote
    private let outbox: Outbox

    public init(db: DbQueue, remote: Remote, outbox: Outbox) {
        self.db = db
        self.remote = remote
        self.outbox = outbox
    }

    public func load() async {
        for (_, row) in await db.all(StickerRow.self, .stickers) { rows[row.id] = row }
        publish()
    }

    private func publish() {
        stickers = rows.values.filter { !$0.deleted }.compactMap(stickerOf).sorted {
            $0.number != $1.number ? $0.number < $1.number : $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id
        }
        for listener in listeners.values { listener() }
    }

    /// By number, then age.
    public func list() -> [Sticker] { stickers }

    public func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        nextListener += 1
        let id = nextListener
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    /// The change is on the device (in memory) at once, so two quick saves
    /// cannot take the same number; the local write and the upload follow.
    private func change(_ row: StickerRow) {
        rows[row.id] = row
        let writes = [Write.put(.stickers, row.id, row)] + outbox.queue([.sticker(row: row)])
        publish()
        let db = self.db
        let outbox = self.outbox
        lastCommit = Task { @MainActor in
            do {
                try await db.write(writes)
                await outbox.flush()
            } catch {
                NSLog("Altu Draw: saving the stickers failed: \(error)")
            }
        }
    }

    /// Save a sticker under the lowest free number, which is returned.
    @discardableResult
    public func add(_ sticker: Sticker) -> Int {
        let free = lowestFreeNumber(stickers.map(\.number))
        var numbered = sticker
        numbered.number = free
        if numbered.createdAt <= 0 { numbered.createdAt = nowMs() }
        guard let row = try? rowOfSticker(numbered) else { return 0 }
        change(row)
        return free
    }

    public func remove(_ id: String) {
        guard var row = rows[id], !row.deleted else { return }
        row.deleted = true
        row.updated_at = isoString()
        change(row)
    }

    /// The rows of the stickers that are not deleted (for the account export).
    public func liveRows() -> [StickerRow] { rows.values.filter { !$0.deleted }.sorted { $0.id < $1.id } }

    /// Reload the collection from the server, unsent changes on top.
    public func refresh() async throws {
        if let refreshing {
            try await refreshing.value
            return
        }
        let task = Task { @MainActor in
            defer { self.refreshing = nil }
            try await self.reload()
        }
        refreshing = task
        try await task.value
    }

    private func reload() async throws {
        let server = try await remote.listStickers()
        var next: [String: StickerRow] = [:]
        for row in server { next[row.id] = row }
        for op in outbox.pendingOps() {
            if case .sticker(let row) = op { next[row.id] = row }
        }
        func stamp(_ rows: [String: StickerRow]) -> String {
            rows.values.map { "\($0.id):\(parseTime($0.updated_at)):\($0.deleted):\($0.number)" }.sorted().joined(separator: "|")
        }
        let same = stamp(next) == stamp(rows)
        let gone = rows.keys.filter { next[$0] == nil }
        rows = next
        if same { return }
        try await db.write(next.map { Write.put(.stickers, $0.key, $0.value) } + gone.map { Write.delete(.stickers, $0) })
        publish()
    }
}
